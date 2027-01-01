package com.betterrail.ui

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.provider.CalendarContract
import android.util.Log
import android.widget.Toast
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.net.toUri
import com.betterrail.R
import com.betterrail.data.links.RouteShareLink
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.time.IsraelTime
import com.google.android.play.core.review.ReviewManagerFactory

/** Links, sharing, the store and the calendar: what the RN app did through Linking, InAppBrowser, Share and expo-calendar. */
object ExternalActions {
    private const val TAG = "ExternalActions"
    const val STORE_URL = "market://details?id=com.betterrail"
    const val STORE_WEB_URL = "https://play.google.com/store/apps/details?id=com.betterrail"

    /** The store app, else the store's web page; false when neither opens. */
    fun openStore(context: Context): Boolean = openExternal(context, STORE_URL) || openExternal(context, STORE_WEB_URL)
    private const val SUPPORT_BETTER_RAIL_URL = "https://buy.stripe.com/9B67sLc1oaw41mN2tQfw400"
    private const val WEBSITE_URL = "https://better-rail.co.il/"

    /** RN openLink: an in-app browser tab (Custom Tabs), or any app that opens the link. */
    fun openLink(context: Context, url: String) {
        if (!openInTab(context, url)) Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
    }

    /** RN openSupportBetterRail: Stripe's tip page in the app language; false when nothing opens it. */
    fun openSupport(context: Context, source: String): Boolean {
        // Stripe carries the utm tags over to the thank-you page
        val language = AppLanguages.current(context).code
        return openInTab(context, "$SUPPORT_BETTER_RAIL_URL?locale=$language&utm_source=android&utm_content=$source")
    }

    private fun openInTab(context: Context, url: String): Boolean = try {
        CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(context, url.toUri())
        true
    } catch (e: ActivityNotFoundException) {
        openExternal(context, url)
    }

    /** Hands the link to the app that owns it (the store, mail, X); false when none can. */
    fun openExternal(context: Context, url: String): Boolean = try {
        context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: ActivityNotFoundException) {
        false
    }

    /** RN openInMaps: whatever handles `geo:` (a maps app), on a place, named; else the place on the web. */
    fun openInMaps(context: Context, lat: Double, lon: Double, name: String) {
        val label = android.net.Uri.encode(name)
        if (!openExternal(context, "geo:$lat,$lon?q=$lat,$lon($label)")) openLink(context, "https://www.google.com/maps/search/?api=1&query=$lat,$lon")
    }

    /** RN app-share-sheet: the app's link with a short message. */
    fun shareApp(context: Context) {
        val text = "${context.getString(R.string.settings_shareMessage)} $WEBSITE_URL"
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_SUBJECT, "Better Rail")
            .putExtra(Intent.EXTRA_TEXT, text)
        context.startActivity(Intent.createChooser(intent, "Better Rail"))
    }

    /** RN openStoreReviewPage: the store's page, or the in-app review when the store can't open. */
    fun openStoreReviewPage(context: Context) {
        if (!openExternal(context, STORE_URL)) context.findActivity()?.let(::requestStoreReview)
    }

    /** RN requestStoreReview: Play's in-app review. Best effort; Play decides whether it shows. */
    fun requestStoreReview(activity: Activity, onDone: () -> Unit = {}) {
        val manager = ReviewManagerFactory.create(activity)
        manager.requestReviewFlow().addOnCompleteListener { request ->
            if (!request.isSuccessful) {
                Log.i(TAG, "In-app review unavailable")
                return@addOnCompleteListener
            }
            // The rider may have left while Play answered
            if (activity.isFinishing || activity.isDestroyed) return@addOnCompleteListener
            manager.launchReviewFlow(activity, request.result).addOnCompleteListener { onDone() }
        }
    }

    /**
     * RN addRouteToCalendar: the calendar app's new-event screen, filled in. The rider saves it there, so the app needs
     * no calendar permission and never writes events itself.
     */
    fun addRouteToCalendar(context: Context, route: RouteItem, stations: StationsRepository) {
        Analytics.track("add_route_to_calendar")
        val language = AppLanguages.current(context)
        val name = { id: Int -> stations[id.toString()]?.name(language).orEmpty() }
        val originId = route.trains.first().originStationId
        val destinationId = route.trains.last().destinationStationId
        val origin = name(originId)
        val destination = name(destinationId)
        val notes = route.trains.flatMapIndexed { index, train ->
            val leg = buildList {
                add(context.getString(R.string.plan_trainFromToStation, train.trainNumber.toString(), name(train.originStationId), name(train.destinationStationId)))
                // Platform 0 means the platform wasn't set yet
                if (train.originPlatform != 0) add("${context.getString(R.string.routeDetails_platform)} ${train.originPlatform}")
            }
            if (index == 0) leg else listOf("${context.getString(R.string.routeDetails_changeAt)}${name(train.originStationId)}") + leg
        }.joinToString("\n")
        // Calendar events have no link field on Android, so the journey's page goes under the notes
        val url = RouteShareLink.make(route, originId.toString(), destinationId.toString(), language, stations::get)?.url
        val description = listOfNotNull(notes, url).joinToString("\n\n")
        val intent = Intent(Intent.ACTION_INSERT, CalendarContract.Events.CONTENT_URI)
            .putExtra(CalendarContract.Events.TITLE, context.getString(R.string.plan_rideTo, destination))
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, route.departureTime.atZone(IsraelTime.zone).toInstant().toEpochMilli())
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, route.arrivalTime.atZone(IsraelTime.zone).toInstant().toEpochMilli())
            .putExtra(CalendarContract.Events.EVENT_LOCATION, context.getString(R.string.plan_trainStation, origin))
            .putExtra(CalendarContract.Events.DESCRIPTION, description)
            // Train times are Israel times, wherever the phone is
            .putExtra(CalendarContract.Events.EVENT_TIMEZONE, IsraelTime.zone.id)
        try {
            context.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
        }
    }
}

fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}
