package com.betterrail.ui.routeshare

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.betterrail.R
import com.betterrail.data.links.RouteShareLink
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val WHATSAPP = "com.whatsapp"
private const val TELEGRAM = "org.telegram.messenger"

private enum class ShareTarget(val id: String) { WhatsApp("whatsapp"), Messages("messages"), Telegram("telegram"), Copy("copy"), More("more") }

/**
 * What a route's Share opens (RN route-share-sheet.tsx): the link preview the recipient will get, and a row of places
 * to send it — WhatsApp first, then Messages and Telegram when they're there, Copy Link, and the system chooser for the
 * rest. Only the link is shared: chat apps unfurl it into the same picture.
 */
@Composable
fun RouteShareSheet(link: RouteShareLink, photo: String?, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val haptics = rememberHaptics()
    val sheetState = rememberBottomSheetState(initialValue = SheetValue.Hidden, enabledValues = setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    var copied by remember { mutableStateOf(false) }
    val targets = remember(context) { availableTargets(context) }

    LaunchedEffect(Unit) { Analytics.track("route_share_opened") }
    LaunchedEffect(copied) {
        if (!copied) return@LaunchedEffect
        delay(1600)
        copied = false
    }

    val shared = { target: ShareTarget -> Analytics.track("route_shared", mapOf("target" to target.id)) }
    val dismiss = { scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() } }
    // Another app or the chooser takes over, so the sheet goes
    val launch = { target: ShareTarget, intent: Intent, fallback: Intent? ->
        val started = listOfNotNull(intent, fallback).any { candidate ->
            try {
                context.startActivity(candidate)
                true
            } catch (e: ActivityNotFoundException) {
                false
            }
        }
        if (started) {
            shared(target)
            dismiss()
        } else {
            Toast.makeText(context, R.string.common_error, Toast.LENGTH_SHORT).show()
        }
    }
    val share = { target: ShareTarget ->
        val url = link.url
        when (target) {
            // The app when it's there, else WhatsApp's own page, which hands over to the app or the web
            ShareTarget.WhatsApp -> {
                val web = Intent(Intent.ACTION_VIEW, "https://api.whatsapp.com/send?text=${Uri.encode(url)}".toUri())
                if (isInstalled(context, WHATSAPP)) launch(target, sendIntent(url).setPackage(WHATSAPP), web) else launch(target, web, null)
            }
            ShareTarget.Messages -> launch(target, Intent(Intent.ACTION_SENDTO, "smsto:".toUri()).putExtra("sms_body", url), null)
            ShareTarget.Telegram -> launch(target, sendIntent(url).setPackage(TELEGRAM), null)
            ShareTarget.Copy -> {
                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(link.title, url))
                haptics.perform(HapticFeedbackType.Confirm)
                shared(target)
                copied = true
            }
            ShareTarget.More -> launch(target, Intent.createChooser(sendIntent(url).putExtra(Intent.EXTRA_TITLE, link.title), null), null)
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = colors.formSheet) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 12.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Text(
                stringResource(R.string.shareRoute_title),
                style = skin.heading(20f),
                color = colors.text,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().semantics { heading() },
            )
            Preview(link, photo)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
                targets.forEach { target ->
                    TargetButton(target, copied, Modifier.weight(1f)) { share(target) }
                }
            }
        }
    }
}

/** The card as a chat app unfurls the link: the picture, then the title and the site */
@Composable
private fun Preview(link: RouteShareLink, photo: String?) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val shape = RoundedCornerShape(20.dp)
    val label = stringResource(R.string.shareRoute_previewLabel, link.routePhrase, link.date, link.departure, link.arrival)
    Column(
        Modifier
            .fillMaxWidth()
            .shadow(8.dp, shape)
            .clip(shape)
            .background(colors.secondaryBackground)
            .clearAndSetSemantics { contentDescription = label },
    ) {
        RouteShareCard(link, photo, Modifier.fillMaxWidth())
        // In the page's direction, like the card above it
        CompositionLocalProvider(LocalLayoutDirection provides if (link.isHebrew) LayoutDirection.Rtl else LayoutDirection.Ltr) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp)) {
                Text(link.title, style = skin.label(15f, FontWeight.Bold), color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(link.url.toUri().host.orEmpty(), style = skin.label(13f), color = colors.label, maxLines = 1)
            }
        }
    }
}

@Composable
private fun TargetButton(target: ShareTarget, copied: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val label = when (target) {
        ShareTarget.WhatsApp -> R.string.shareRoute_whatsapp
        ShareTarget.Messages -> R.string.shareRoute_messages
        ShareTarget.Telegram -> R.string.shareRoute_telegram
        ShareTarget.Copy -> if (copied) R.string.shareRoute_copied else R.string.shareRoute_copyLink
        ShareTarget.More -> R.string.shareRoute_more
    }
    Column(
        modifier.clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = onClick).padding(vertical = 4.dp).testTag("route-share-${target.id}"),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        val neutral = colors.text.copy(alpha = 0.1f)
        val circle = Modifier.size(60.dp).clip(CircleShape)
        Box(
            circle.background(
                when (target) {
                    ShareTarget.WhatsApp -> Color(0xFF25D366)
                    ShareTarget.Telegram -> Color.White
                    ShareTarget.Messages -> Color(0xFF34C759)
                    else -> neutral
                },
            ),
            contentAlignment = Alignment.Center,
        ) {
            when (target) {
                ShareTarget.WhatsApp -> Icon(painterResource(R.drawable.share_whatsapp), null, Modifier.size(30.dp), tint = Color.White)
                ShareTarget.Telegram -> Icon(painterResource(R.drawable.share_telegram), null, Modifier.size(60.dp), tint = Color(0xFF26A5E4))
                ShareTarget.Messages -> Icon(painterResource(R.drawable.share_message), null, Modifier.size(28.dp), tint = Color.White)
                ShareTarget.Copy -> Crossfade(copied, label = "copied") { done ->
                    if (done) Icon(Icons.Filled.Check, null, Modifier.size(26.dp), tint = colors.text)
                    else Icon(painterResource(R.drawable.share_link), null, Modifier.size(26.dp), tint = colors.text)
                }
                ShareTarget.More -> Icon(painterResource(R.drawable.share_more), null, Modifier.size(26.dp), tint = colors.text)
            }
        }
        Crossfade(label, label = "label") { text ->
            Text(
                stringResource(text),
                style = BetterRailTheme.skin.label(12f),
                color = colors.text,
                textAlign = TextAlign.Center,
                maxLines = 2,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

private fun sendIntent(url: String) = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)

private fun isInstalled(context: Context, packageName: String) = context.packageManager.getLaunchIntentForPackage(packageName) != null

private fun availableTargets(context: Context) = ShareTarget.entries.filter { target ->
    when (target) {
        ShareTarget.Messages -> Intent(Intent.ACTION_SENDTO, "smsto:".toUri()).resolveActivity(context.packageManager) != null
        ShareTarget.Telegram -> isInstalled(context, TELEGRAM)
        else -> true
    }
}
