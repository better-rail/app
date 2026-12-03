package com.betterrail.ui.voucher

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.util.Log
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull

/**
 * Reads the voucher code SMS through the SMS User Consent API: the rider approves sharing that one message, so the app
 * needs no SMS permission and Israel Railways' text needs no app hash (RN SmsUserConsentModule). Main thread only.
 */
object SmsUserConsent {
    private const val TAG = "SmsUserConsent"
    private const val GMS_PACKAGE = "com.google.android.gms"
    private const val URI_GRANT_FLAGS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION

    private var receiver: BroadcastReceiver? = null
    /** Play services' prompt, held until the code screen is in the foreground to show it */
    internal val consentIntent = MutableStateFlow<Intent?>(null)

    /** Listens for the next SMS for up to five minutes, replacing an earlier listen. False without Play services. */
    fun start(context: Context): Boolean {
        val app = context.applicationContext
        stop(app)
        if (GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(app) != ConnectionResult.SUCCESS) return false
        val smsReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = onSmsRetrieved(app, this, intent)
        }
        return try {
            ContextCompat.registerReceiver(app, smsReceiver, IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION), SmsRetriever.SEND_PERMISSION, null, ContextCompat.RECEIVER_EXPORTED)
            receiver = smsReceiver
            SmsRetriever.getClient(app).startSmsUserConsent(null).addOnFailureListener {
                if (receiver === smsReceiver) unregister(app)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "Couldn't listen for the SMS", e)
            unregister(app)
            false
        }
    }

    fun stop(context: Context) {
        unregister(context.applicationContext)
        consentIntent.value = null
    }

    private fun onSmsRetrieved(context: Context, smsReceiver: BroadcastReceiver, intent: Intent) {
        if (intent.action != SmsRetriever.SMS_RETRIEVED_ACTION || receiver !== smsReceiver) return
        val status = IntentCompat.getParcelableExtra(intent, SmsRetriever.EXTRA_STATUS, Status::class.java) ?: return
        when (status.statusCode) {
            CommonStatusCodes.SUCCESS -> {
                // Each listen delivers a single message
                unregister(context)
                val consent = IntentCompat.getParcelableExtra(intent, SmsRetriever.EXTRA_CONSENT_INTENT, Intent::class.java) ?: return
                // Only Play services' own prompt, without passing on access to the app's content URIs
                if (consent.resolveActivity(context.packageManager)?.packageName != GMS_PACKAGE) return
                consent.removeFlags(URI_GRANT_FLAGS)
                consentIntent.value = consent
            }
            CommonStatusCodes.TIMEOUT -> unregister(context)
        }
    }

    private fun unregister(context: Context) {
        val current = receiver ?: return
        receiver = null
        try {
            context.unregisterReceiver(current)
        } catch (e: IllegalArgumentException) {
            // Already unregistered
        }
    }
}

/** Shows the consent prompt while the screen is resumed, and hands over the SMS the rider shared. */
@Composable
fun SmsUserConsentEffect(onMessage: (String) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val latest by rememberUpdatedState(onMessage)
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val message = result.data?.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE)
        if (result.resultCode == Activity.RESULT_OK && message != null) latest(message)
    }
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            SmsUserConsent.consentIntent.filterNotNull().collect { intent ->
                SmsUserConsent.consentIntent.value = null
                // The rider types the code instead if the prompt can't open
                runCatching { launcher.launch(intent) }.onFailure { Log.w("SmsUserConsent", "Couldn't show the prompt", it) }
            }
        }
    }
}
