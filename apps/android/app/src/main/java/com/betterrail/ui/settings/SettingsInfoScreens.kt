package com.betterrail.ui.settings

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.BuildConfig
import com.betterrail.R
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DataReset
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.telemetry.TelemetryConsent
import kotlinx.coroutines.flow.combine
import com.betterrail.ui.ExternalActions
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.components.SettingRow
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.theme.BetterRailTheme
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

/** The about screen (settings-about-screen.tsx): the app, feedback by email, attributions, privacy and the source. */
@Composable
fun AboutScreen(onBack: () -> Unit, onPrivacy: () -> Unit) {
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    var mailFailed by remember { mutableStateOf(false) }
    SettingsScaffold(stringResource(R.string.settings_about), onBack) {
        SettingsGroup {
            Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Image(
                    painterResource(R.drawable.app_icon),
                    contentDescription = null,
                    modifier = Modifier.padding(bottom = 16.dp).size(120.dp).shadow(4.dp, RoundedCornerShape(20.dp)).clip(RoundedCornerShape(20.dp)),
                )
                Text(stringResource(R.string.settings_aboutText), style = BetterRailTheme.skin.label(18f), color = colors.text, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 8.dp))
            }
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_feedback), icon = "📨", onClick = { if (!sendFeedback(context)) mailFailed = true })
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_imageAttribution), icon = "🖼", onClick = {
                ExternalActions.openLink(context, "https://better-rail.co.il/image-attributions/")
            })
            SettingRow(stringResource(R.string.settings_privacy), icon = "✋", chevron = true, onClick = onPrivacy)
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_sourceCode), icon = "🔧", externalLink = true, onClick = {
                ExternalActions.openExternal(context, "https://github.com/guytepper/better-rail")
            })
        }
    }
    if (mailFailed) {
        AlertDialog(
            onDismissRequest = { mailFailed = false },
            text = { Text(stringResource(R.string.settings_feedbackMailError)) },
            confirmButton = { TextButton(onClick = { mailFailed = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

/** RN's mailto link: a Hebrew subject and the app and device details below room to write. */
private fun sendFeedback(context: android.content.Context): Boolean {
    val deviceLocale = AppLanguage.fromLocale(android.content.res.Resources.getSystem().configuration.locales[0].language).code
    val body = "\n".repeat(10) + "---\n" +
        "App: Better Rail ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})\n" +
        "Device: ${Build.BOARD} (${Build.VERSION.RELEASE})\n" +
        "App Locale: ${AppLanguages.current(context).code}\n" +
        "Device Locale: $deviceLocale\n"
    val uri = Uri.parse("mailto:feedback@better-rail.co.il?subject=${Uri.encode("פידבק על Better Rail")}&body=${Uri.encode(body)}")
    return try {
        context.startActivity(Intent(Intent.ACTION_SENDTO, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: android.content.ActivityNotFoundException) {
        false
    }
}

@HiltViewModel
class PrivacyViewModel @Inject constructor(
    app: android.app.Application,
    private val stores: AppStores,
    private val reset: DataReset,
) : AndroidViewModel(app) {
    /** The durable record, the one authority; the stores' mirror only while no choice was recorded yet */
    val telemetryDisabled: StateFlow<Boolean> = combine(
        com.betterrail.data.telemetry.ConsentRecord.observe(app),
        combine(stores.user.data, stores.appFlags.data, TelemetryConsent::disabled).catch { emit(false) },
    ) { record, mirror -> record?.disabled ?: mirror }
        .stateIn(viewModelScope, SharingStarted.Eagerly, false)

    /** RN onTelemetryToggle: the user store and the legacy `telemetry_disabled` flag move together. */
    fun setTelemetryDisabled(disabled: Boolean) {
        // Counted while analytics are on: before opting out, after opting back in
        if (disabled) Analytics.track("telemetry_disabled")
        Telemetry.setEnabled(getApplication(), stores, !disabled)
        if (!disabled) Analytics.track("telemetry_enabled")
    }

    /** The reset runs in its own scope; this screen only waits for it to finish */
    fun deleteAllData(onDone: () -> Unit) {
        val job = reset.start()
        viewModelScope.launch {
            job.join()
            onDone()
        }
    }
}

/** Privacy (settings-privacy-screen.tsx): the policy, the telemetry switch and deleting everything. */
@Composable
fun PrivacyScreen(onBack: () -> Unit, onDataDeleted: () -> Unit, viewModel: PrivacyViewModel = hiltViewModel()) {
    val context = LocalContext.current
    val disabled by viewModel.telemetryDisabled.collectAsStateWithLifecycle()
    var confirmDelete by remember { mutableStateOf(false) }
    val policyLink = stringResource(R.string.settings_privacyPolicyLink)
    SettingsScaffold(stringResource(R.string.settings_privacy), onBack) {
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_privacyPolicy), onClick = { ExternalActions.openLink(context, policyLink) })
            SettingRow(stringResource(R.string.settings_disableTelemetry), toggle = disabled, onToggle = viewModel::setTelemetryDisabled)
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_deleteAllData), onClick = { confirmDelete = true })
        }
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.settings_deleteAllData)) },
            text = { Text(stringResource(R.string.settings_deleteAllDataConfirm)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    viewModel.deleteAllData(onDataDeleted)
                }) { Text(stringResource(R.string.common_ok), color = BetterRailTheme.colors.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

private const val X_DEEP_LINK = "twitter://user?screen_name=better_rail"
private const val X_WEB_URL = "https://x.com/better_rail"
private const val DISCORD_INVITE_URL = "https://discord.gg/uJ65ABeQsh"
private const val X_PATH = "M18.244 2.25h3.308l-7.227 8.26 8.502 11.24H16.17l-5.214-6.817L4.99 21.75H1.68l7.73-8.835L1.254 2.25H8.08l4.713 6.231zm-1.161 17.52h1.833L7.084 4.126H5.117z"
// Arc flags spaced out: Compose's PathParser misreads packed flags like "00-4.8"
private const val DISCORD_PATH = "M20.317 4.3698a19.7913 19.7913 0 0 0 -4.8851 -1.5152 .0741 .0741 0 0 0 -.0785 .0371c-.211 .3753 -.4447 .8648 -.6083 1.2495 -1.8447 -.2762 -3.68 -.2762 -5.4868 0 -.1636 -.3933 -.4058 -.8742 -.6177 -1.2495a.077 .077 0 0 0 -.0785 -.037 19.7363 19.7363 0 0 0 -4.8852 1.515 .0699 .0699 0 0 0 -.0321 .0277C.5334 9.0458 -.319 13.5799 .0992 18.0578a.0824 .0824 0 0 0 .0312 .0561c2.0528 1.5076 4.0413 2.4228 5.9929 3.0294a.0777 .0777 0 0 0 .0842 -.0276c.4616 -.6304 .8731 -1.2952 1.226 -1.9942a.076 .076 0 0 0 -.0416 -.1057c-.6528 -.2476 -1.2743 -.5495 -1.8722 -.8923a.077 .077 0 0 1 -.0076 -.1277c.1258 -.0943 .2517 -.1923 .3718 -.2914a.0743 .0743 0 0 1 .0776 -.0105c3.9278 1.7933 8.18 1.7933 12.0614 0a.0739 .0739 0 0 1 .0785 .0095c.1202 .099 .246 .1981 .3728 .2924a.077 .077 0 0 1 -.0066 .1276 12.2986 12.2986 0 0 1 -1.873 .8914 .0766 .0766 0 0 0 -.0407 .1067c.3604 .698 .7719 1.3628 1.225 1.9932a.076 .076 0 0 0 .0842 .0286c1.961 -.6067 3.9495 -1.5219 6.0023 -3.0294a.077 .077 0 0 0 .0313 -.0552c.5004 -5.177 -.8382 -9.6739 -3.5485 -13.6604a.061 .061 0 0 0 -.0312 -.0286zM8.02 15.3312c-1.1825 0 -2.1569 -1.0857 -2.1569 -2.419 0 -1.3332 .9555 -2.4189 2.157 -2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332 -.9555 2.4189 -2.1569 2.4189zm7.9748 0c-1.1825 0 -2.1569 -1.0857 -2.1569 -2.419 0 -1.3332 .9554 -2.4189 2.1569 -2.4189 1.2108 0 2.1757 1.0952 2.1568 2.419 0 1.3332 -.946 2.4189 -2.1568 2.4189Z"

/** Discord and X under the version (social-links.tsx). */
@Composable
internal fun SocialLinks() {
    val context = LocalContext.current
    val tint = BetterRailTheme.colors.dim
    val open = { network: String, deepLink: String, web: String ->
        Analytics.track("social_link_press", mapOf("source" to "settings", "network" to network))
        // The app when it's installed, else the website
        if (!ExternalActions.openExternal(context, deepLink)) ExternalActions.openLink(context, web)
    }
    Row(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterHorizontally)) {
        SocialIcon(DISCORD_PATH, "Discord", tint) { open("discord", DISCORD_INVITE_URL, DISCORD_INVITE_URL) }
        SocialIcon(X_PATH, "X", tint) { open("x", X_DEEP_LINK, X_WEB_URL) }
    }
}

@Composable
private fun SocialIcon(pathData: String, label: String, tint: Color, onClick: () -> Unit) {
    val path = remember(pathData) { PathParser().parsePathString(pathData).toPath() }
    Box(
        // 30dp as RN's buttons, so the icons sit as close together
        Modifier.size(30.dp).clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(22.dp)) {
            scale(size.width / 24f, pivot = androidx.compose.ui.geometry.Offset.Zero) { drawPath(path, tint) }
        }
    }
}

/** Shown instead of the app when the `force-app-update` flag's minimum version is above this one (force-update-screen.tsx). */
@Composable
fun ForceUpdateScreen() {
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    var storeFailed by remember { mutableStateOf(false) }
    if (storeFailed) {
        AlertDialog(
            onDismissRequest = { storeFailed = false },
            title = { Text(stringResource(R.string.common_error)) },
            confirmButton = { TextButton(onClick = { storeFailed = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
    Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("🚂", fontSize = 64.sp, modifier = Modifier.padding(bottom = 8.dp))
            Text(stringResource(R.string.forceUpdate_title), style = BetterRailTheme.skin.label(24f, FontWeight.Bold), color = colors.text, textAlign = TextAlign.Center)
            Text(stringResource(R.string.forceUpdate_description), style = BetterRailTheme.skin.label(16f).copy(lineHeight = 24.sp), color = colors.text, textAlign = TextAlign.Center)
            PrimaryButton(stringResource(R.string.forceUpdate_button), onClick = {
                Analytics.track("force_update_store_press")
                if (!ExternalActions.openStore(context)) storeFailed = true
            })
        }
    }
}
