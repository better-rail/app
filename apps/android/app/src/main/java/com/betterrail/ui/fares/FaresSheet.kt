package com.betterrail.ui.fares

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.R
import com.betterrail.data.cache.QueryState
import com.betterrail.data.fares.FareLogic
import com.betterrail.data.fares.FareProfile
import com.betterrail.data.fares.FarePrices
import com.betterrail.data.fares.FaresRepository
import com.betterrail.data.fares.FareLookup
import com.betterrail.data.fares.RouteFare
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.vouchers.isConnectionError
import com.betterrail.ui.components.LoadingIndicator
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class FaresUi(
    val fare: QueryState<FareLookup> = QueryState(isFetching = true),
    val profiles: QueryState<List<FareProfile>> = QueryState(isFetching = true),
    val profileCode: Int = FareLogic.DEFAULT_PROFILE_ID,
)

@HiltViewModel(assistedFactory = FaresViewModel.Factory::class)
class FaresViewModel @AssistedInject constructor(
    @Assisted("origin") originId: String,
    @Assisted("destination") destinationId: String,
    private val fares: FaresRepository,
    private val userData: UserDataRepository,
) : ViewModel() {
    @AssistedFactory
    interface Factory {
        fun create(@Assisted("origin") originId: String, @Assisted("destination") destinationId: String): FaresViewModel
    }

    val ui: StateFlow<FaresUi> = combine(fares.routeFare(originId, destinationId), fares.profiles(), userData.settings) { fare, profiles, settings ->
        FaresUi(fare, profiles, settings.profileCode)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), FaresUi())

    fun select(profile: FareProfile) {
        viewModelScope.launch { userData.updateSettings { it.copy(profileCode = profile.id) } }
        Analytics.track("fare_profile_selected", mapOf("profileId" to profile.id))
    }

    fun retry() = fares.retry()
}

private val profileLabels = mapOf(
    0 to R.string.profileCodes_general,
    3 to R.string.profileCodes_studentExtended,
    4 to R.string.profileCodes_seniorCitizen,
    5 to R.string.profileCodes_disabled,
    6 to R.string.profileCodes_visuallyImpaired,
    19 to R.string.profileCodes_studentRegular,
    33 to R.string.profileCodes_youth,
    34 to R.string.profileCodes_nationalService,
    36 to R.string.profileCodes_police,
    37 to R.string.profileCodes_prisonService,
    40 to R.string.profileCodes_socialSecurity,
    41 to R.string.profileCodes_terrorVictims,
    43 to R.string.profileCodes_visuallyImpairedEscort,
    45 to R.string.profileCodes_zahavKav,
    47 to R.string.profileCodes_young,
    48 to R.string.profileCodes_peripheryResident,
    49 to R.string.profileCodes_dischargedSoldier,
)

/**
 * Ticket fares for the route, per passenger profile (RN fares-screen.tsx). The prices come from the server's snapshot of
 * Israel Railways' tariff; the chosen profile is remembered in settings.
 */
@Composable
fun FaresSheet(originId: String, destinationId: String, onDismiss: () -> Unit) {
    val viewModel = hiltViewModel<FaresViewModel, FaresViewModel.Factory>(
        key = "fares-$originId-$destinationId",
        creationCallback = { it.create(originId, destinationId) },
    )
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val language = currentLanguage()
    val haptics = rememberHaptics()
    // Station ids aren't sent, unlike RN's fares_opened
    LaunchedEffect(Unit) { Analytics.track("fares_opened") }

    val labels = profileLabels.mapValues { (_, res) -> stringResource(res) }
    val name = { profile: FareProfile -> FareLogic.profileName(profile, language, labels[profile.id]) }
    val profileList = ui.profiles.data.orEmpty().filterNot(FareLogic::ridesFree)
    val selected = profileList.firstOrNull { it.id == ui.profileCode } ?: profileList.firstOrNull { it.id == FareLogic.DEFAULT_PROFILE_ID }
    val isLoading = ui.fare.isInitialLoading || ui.profiles.isInitialLoading
    val failed = (ui.fare.error != null && ui.fare.data == null && !ui.fare.isFetching) || (ui.profiles.error != null && ui.profiles.data == null && !ui.profiles.isFetching)
    // The phone couldn't reach us at all (worth retrying), or the server has no tariff to serve
    val offline = isConnectionError(ui.fare.error ?: ui.profiles.error)

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = BetterRailTheme.colors.formSheet) {
        // Scrolls when a large font or landscape leaves too little room
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 4.dp, bottom = 32.dp).navigationBarsPadding()) {
            Text(stringResource(R.string.fares_title), style = skin.heading(24f), color = colors.text, modifier = Modifier.padding(bottom = 12.dp))

            ProfileSelect(
                label = stringResource(R.string.profileCodes_passengerProfile),
                value = selected?.let(name) ?: stringResource(R.string.profileCodes_general),
                profiles = profileList,
                selectedId = selected?.id,
                name = name,
                onSelect = {
                    haptics.perform(HapticFeedbackType.ContextClick)
                    viewModel.select(it)
                },
            )

            val fare = ui.fare.data?.fare
            when {
                isLoading -> Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator(Modifier.size(56.dp), color = colors.dim)
                }
                failed -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                    Message(stringResource(if (offline) R.string.fares_connectionError else R.string.fares_unavailable))
                    if (offline) {
                        TextButton(onClick = {
                            haptics.perform(HapticFeedbackType.ContextClick)
                            viewModel.retry()
                        }) {
                            Text(stringResource(R.string.common_tryAgain), style = skin.label(16f, FontWeight.Medium), color = colors.accentText)
                        }
                    }
                }
                fare == null -> Message(stringResource(R.string.fares_noFareForRoute))
                else -> {
                    val discounted = FareLogic.discountedPrices(fare.prices, selected)
                    val rates = selected?.discounts ?: FarePrices(0.0, 0.0, 0.0)
                    SettingsGroup {
                        PriceRow(stringResource(R.string.fares_singleRide), fare.prices.single, discounted.single, rates.single)
                        PriceRow(stringResource(R.string.fares_dailyPass), fare.prices.daily, discounted.daily, rates.daily)
                        PriceRow(stringResource(R.string.fares_monthlyPass), fare.prices.monthly, discounted.monthly, rates.monthly)
                    }
                    if (selected != null && FareLogic.hasMonthlyOnlyDiscount(selected)) Hint(stringResource(R.string.fares_monthlyOnlyDiscount))
                    // The rail API's footnote reads as legalese and also comes with monthly-only profiles, so it isn't shown
                    if (selected?.discountAtTopUp == true) Hint(stringResource(R.string.fares_topUpDiscount))
                }
            }
        }
    }
}

@Composable
private fun ProfileSelect(
    label: String,
    value: String,
    profiles: List<FareProfile>,
    selectedId: Int?,
    name: (FareProfile) -> String,
    onSelect: (FareProfile) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    var expanded by remember { mutableStateOf(false) }
    Box(Modifier.padding(bottom = 16.dp)) {
        Surface(
            onClick = { expanded = true },
            enabled = profiles.isNotEmpty(),
            shape = RoundedCornerShape(10.dp),
            color = colors.secondaryBackground,
            shadowElevation = 1.dp,
            modifier = Modifier.fillMaxWidth().height(64.dp).semantics { contentDescription = "$label, $value" },
        ) {
            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(36.dp).background(Color(0x1F007AFF), CircleShape), contentAlignment = Alignment.Center) {
                    PersonIcon(Color(0xFF007AFF))
                }
                Column(Modifier.weight(1f)) {
                    Text(label, style = skin.label(12.5f, FontWeight.Medium), color = colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(value, style = skin.label(17f, FontWeight.SemiBold), color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            profiles.forEach { profile ->
                DropdownMenuItem(
                    text = { Text(name(profile)) },
                    trailingIcon = if (profile.id == selectedId) ({ Text("✓", color = colors.accentText) }) else null,
                    onClick = {
                        expanded = false
                        onSelect(profile)
                    },
                )
            }
        }
    }
}

/** The RN sheet's SVG person: a head and shoulders, stroked. */
@Composable
private fun PersonIcon(color: Color) {
    Canvas(Modifier.size(18.dp)) {
        val unit = size.width / 24f
        val stroke = Stroke(width = 2.2f * unit, cap = StrokeCap.Round)
        drawCircle(color, radius = 4.25f * unit, center = Offset(12f * unit, 8f * unit), style = stroke)
        val shoulders = Path().apply {
            moveTo(4.5f * unit, 20.5f * unit)
            cubicTo(4.5f * unit, 16.9f * unit, 7.9f * unit, 14.5f * unit, 12f * unit, 14.5f * unit)
            cubicTo(16.1f * unit, 14.5f * unit, 19.5f * unit, 16.9f * unit, 19.5f * unit, 20.5f * unit)
        }
        drawPath(shoulders, color, style = stroke)
    }
}

@Composable
private fun PriceRow(label: String, fullPrice: Double, price: Double, rate: Double) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val free = FareLogic.isFree(rate)
    val shown = if (free) stringResource(R.string.fares_free) else FareLogic.formatPrice(price)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp).semantics(mergeDescendants = true) { contentDescription = "$label: $shown" },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = skin.label(16.5f), color = colors.text, modifier = Modifier.weight(1f))
        if (rate > 0) {
            Text(
                FareLogic.formatPrice(fullPrice),
                style = skin.label(14f).copy(textDecoration = TextDecoration.LineThrough),
                color = colors.dim,
                modifier = Modifier.padding(end = 8.dp),
            )
        }
        Text(shown, style = skin.label(18f, FontWeight.Bold), color = colors.text)
    }
}

@Composable
private fun Message(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.label(16f),
        color = BetterRailTheme.colors.dim,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp),
    )
}

@Composable
private fun Hint(text: String) {
    Text(
        text,
        style = BetterRailTheme.skin.label(14f),
        color = BetterRailTheme.colors.text,
        modifier = Modifier.padding(horizontal = 8.dp).padding(bottom = 16.dp).alpha(0.8f),
    )
}
