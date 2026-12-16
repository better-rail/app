package com.betterrail.debug

import androidx.compose.runtime.Composable
import androidx.compose.ui.tooling.preview.Preview
import com.betterrail.data.routes.OvertakingRoute
import com.betterrail.ui.components.RouteCard
import com.betterrail.ui.settings.previewRoute
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference

@Preview(locale = "he", widthDp = 378)
@Preview(locale = "he", widthDp = 326)
@Preview(locale = "ru", widthDp = 351)
@Composable
private fun DelayedTransferWithWaitBadge() {
    val sample = previewRoute()
    val start = sample.departureTime.toLocalDate().atTime(20, 20)
    val end = start.plusMinutes(114)
    val first = sample.trains.first().copy(departureTime = start, arrivalTime = start.plusMinutes(50), delay = 7)
    val second = first.copy(trainNumber = 131, departureTime = start.plusMinutes(60), arrivalTime = end, delay = 0)
    val route = sample.copy(
        departureTime = start, arrivalTime = end, trains = listOf(first, second), delay = first.delay,
        overtakenBy = OvertakingRoute(start.plusMinutes(20), end.minusMinutes(15), listOf(132)),
    )
    BetterRailTheme("telAviv", ColorSchemePreference.Dark) {
        RouteCard(route, showHeader = false, hideSlowTrains = false, isPast = false, onClick = null, twelveHour = false)
    }
}
