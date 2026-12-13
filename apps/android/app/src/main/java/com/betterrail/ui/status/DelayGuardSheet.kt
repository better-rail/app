package com.betterrail.ui.status

import androidx.compose.material3.ModalBottomSheet
import androidx.compose.runtime.Composable
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.status.DelayGuardDraft
import com.betterrail.data.telemetry.Analytics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import java.time.format.DateTimeFormatter

/** The Delay Notifications draft for the train the rider boards first on the route (RN openDelayGuardSheet). */
fun delayGuardDraftOf(route: RouteItem, source: String): DelayGuardDraft? {
    val train = route.trains.firstOrNull() ?: return null
    Analytics.track("delay_guard_sheet_opened", mapOf("source" to source, "trainNumber" to train.trainNumber.toString()))
    return DelayGuardDraft(
        trainNumber = train.trainNumber,
        originStationId = train.originStationId.toString(),
        destinationStationId = train.destinationStationId.toString(),
        departureTime = train.departureTime.format(DateTimeFormatter.ofPattern("HH:mm")),
    )
}

/** Delay Notifications as a sheet over a route (RN's /delay-guard form sheet). */
@Composable
fun DelayGuardSheet(draft: DelayGuardDraft, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = BetterRailTheme.colors.formSheet) {
        DelayGuardSheetContent(draft, onDone = onDismiss)
    }
}
