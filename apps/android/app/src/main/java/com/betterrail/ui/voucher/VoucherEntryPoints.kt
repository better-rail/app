package com.betterrail.ui.voucher

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.PlatformTextStyle
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.R
import com.betterrail.data.prefs.Voucher
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.data.time.locale
import com.betterrail.data.vouchers.VoucherAvailability
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.data.vouchers.VoucherTrain
import com.betterrail.data.vouchers.findRouteVoucher
import com.betterrail.data.vouchers.findUpcomingVoucher
import com.betterrail.data.vouchers.findVouchers
import com.betterrail.data.vouchers.arrival
import com.betterrail.data.vouchers.departure
import androidx.compose.runtime.mutableIntStateOf
import com.betterrail.data.vouchers.trip
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.traininfo.floatingButtonSize
import com.betterrail.ui.use12HourClock
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import java.time.format.DateTimeFormatter
import javax.inject.Inject

@HiltViewModel
class VouchersViewModel @Inject constructor(private val vouchers: VoucherRepository) : ViewModel() {
    /** The stored vouchers; null until read. Starts from the app's last read, so a first frame can show a voucher. */
    val all: StateFlow<List<Voucher>?> = vouchers.data.map { it.vouchers }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), vouchers.lastVouchers)

    fun availability(train: VoucherTrain?): Flow<VoucherAvailability> = vouchers.availability(train)
}

/** Orders, or shows the ordered, Jerusalem – Yitzhak Navon entry voucher for a train (voucher-button.tsx). */
@Composable
fun VoucherButton(train: VoucherTrain, onOrder: (VoucherTrain) -> Unit, onShow: (code: String) -> Unit, viewModel: VouchersViewModel = hiltViewModel()) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    // With booking switched off, the button only opens vouchers the rider already holds
    val flags by FeatureFlags.state.collectAsStateWithLifecycle()
    val enabled = FeatureFlags.vouchersEnabled(flags)
    // A fresh look at the booking window each time the screen comes back
    var resumes by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) {
        resumes++
        onPauseOrDispose { }
    }
    val availability by remember(train, enabled, resumes) { viewModel.availability(if (enabled) train else null) }.collectAsState(VoucherAvailability())
    val all by viewModel.all.collectAsStateWithLifecycle()
    val voucher = all?.let { findVouchers(it, train.trip()).firstOrNull() }
    var soldOutAlert by remember { mutableStateOf(false) }

    // Once the stored vouchers are read, so a held voucher isn't counted as an offer
    LaunchedEffect(availability.isBookable, all != null, voucher == null) {
        if (availability.isBookable && all != null && voucher == null) Analytics.track("voucher_offer_shown")
    }
    if (voucher == null && !availability.isBookable && !availability.isSoldOut) return

    val title = voucherTitle(train.originStationId)
    val status = when {
        voucher != null -> pluralStringResource(R.plurals.voucher_booked, voucher.passengers, voucher.passengers.toString())
        availability.isSoldOut -> stringResource(R.string.voucher_soldOut)
        availability.remaining == null -> null
        else -> stringResource(if (availability.isLow) R.string.voucher_almostSoldOut else R.string.voucher_seatsAvailable, availability.remaining.toString())
    }
    val hint = stringResource(if (voucher != null) R.string.voucher_show else R.string.voucher_book)
    val tint = when {
        voucher != null -> colors.greenText
        availability.isLow -> colors.error
        else -> colors.text
    }
    Surface(
        onClick = {
            if (voucher == null && availability.isSoldOut) {
                soldOutAlert = true
                return@Surface
            }
            haptics.perform(HapticFeedbackType.ContextClick)
            if (voucher != null) onShow(voucher.confirmationCode) else onOrder(train)
        },
        shape = RoundedCornerShape(6.dp),
        color = colors.inputBackground,
        shadowElevation = 3.dp,
        modifier = Modifier.size(floatingButtonSize()).semantics {
            role = Role.Button
            contentDescription = listOfNotNull(title, status, hint).joinToString(", ")
        },
    ) {
        Box(contentAlignment = Alignment.Center) {
            TintedIcon(R.drawable.ic_station_ticket, tint, 26.dp, Modifier.alpha(if (availability.isSoldOut && voucher == null) 0.4f else 1f))
        }
    }
    if (soldOutAlert) {
        AlertDialog(
            onDismissRequest = { soldOutAlert = false },
            title = { Text(title) },
            text = { Text(stringResource(R.string.voucher_soldOut)) },
            confirmButton = { TextButton(onClick = { soldOutAlert = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

// Delays push the real arrival past the scheduled one, so the voucher stays a while longer
private const val ARRIVAL_GRACE_MS = 60 * 60 * 1000L

/**
 * The voucher the rider needs next: kept for the whole live ride on its train, and an hour past arrival otherwise
 * (use-upcoming-voucher.ts). Re-checked when the app resumes and when the shown voucher expires.
 */
@Composable
fun rememberUpcomingVoucher(rideRoute: RouteItem?, viewModel: VouchersViewModel = hiltViewModel()): Voucher? {
    val all by viewModel.all.collectAsStateWithLifecycle()
    var now by remember { mutableStateOf(IsraelTime.now()) }
    LifecycleResumeEffect(Unit) {
        now = IsraelTime.now()
        onPauseOrDispose { }
    }
    val vouchers = all.orEmpty()
    val upcoming = findUpcomingVoucher(vouchers, now.minusNanos(ARRIVAL_GRACE_MS * 1_000_000))
    LaunchedEffect(upcoming) {
        val voucher = upcoming ?: return@LaunchedEffect
        delay(IsraelTime.between(IsraelTime.now(), voucher.arrival()).toMillis() + ARRIVAL_GRACE_MS + 1000)
        now = IsraelTime.now()
    }
    return rideRoute?.let { findRouteVoucher(vouchers, it) } ?: upcoming
}

/** A gold pill in the planner header that opens the voucher for the rider's next Jerusalem train (upcoming-voucher-chip.tsx). */
@Composable
fun UpcomingVoucherChip(voucher: Voucher, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val departure = voucher.departure()
    // Just the time for today's train, with the weekday for a later one
    val time = DateFormatting.time(departure, twelveHour)
    val text = if (departure.toLocalDate() == IsraelTime.now().toLocalDate()) time
    else "${departure.format(DateTimeFormatter.ofPattern("EEE", language.locale()))} $time"
    val title = voucherTitle(voucher.fromStationId)
    val hint = stringResource(R.string.voucher_show)
    val fontScale = minOf(LocalDensity.current.fontScale, 1.3f)
    val pill = RoundedCornerShape(30.dp)
    // A plain pill rather than a Surface, which would stretch it to the 48dp touch size
    Row(
        Modifier
            .padding(start = 8.dp)
            .clip(pill)
            .background(colors.voucherBackground)
            .border(1.dp, colors.voucherBorder, pill)
            .clickable(role = Role.Button) {
                haptics.perform(HapticFeedbackType.ContextClick)
                onClick()
                Analytics.track("voucher_chip_pressed")
            }
            .semantics(mergeDescendants = true) { contentDescription = "$title, $text, $hint" }
            .padding(horizontal = 12.dp, vertical = (4 * fontScale).dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        TintedIcon(R.drawable.ic_station_ticket, colors.voucherText, 18.dp)
        // A tight line box, so the chip fits the header row like the RN pill
        Text(
            text,
            style = BetterRailTheme.skin.label(16f, FontWeight.SemiBold).copy(
                fontFeatureSettings = "tnum",
                lineHeight = 20.sp,
                platformStyle = PlatformTextStyle(includeFontPadding = false),
            ),
            color = colors.voucherText,
        )
    }
}
