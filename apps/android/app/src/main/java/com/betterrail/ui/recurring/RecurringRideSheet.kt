package com.betterrail.ui.recurring

import com.betterrail.data.telemetry.Analytics

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import android.content.Context
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.ToggleButtonDefaults
import androidx.compose.material3.ToggleButtonShapes
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.betterrail.R
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.recurring.MAX_RECURRING_RIDES
import com.betterrail.data.recurring.Trip
import com.betterrail.data.recurring.findRecurringRide
import com.betterrail.data.recurring.isPastOneTimeRide
import com.betterrail.data.recurring.rideToSaveOver
import com.betterrail.data.recurring.weekdayIndex
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.SettingsGroupTitle
import com.betterrail.ui.components.TripHero
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.ride.SystemSettings
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.formSheet
import com.betterrail.ui.use12HourClock
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.UUID

/** Opened from a route (its stations and departure) or from Settings (a saved ride). */
sealed interface RecurringRideTarget {
    data class FromRoute(val originId: Int, val destinationId: Int, val viaStationId: Int?, val departure: LocalDateTime) : RecurringRideTarget
    data class Saved(val rideId: String) : RecurringRideTarget
}

private val LEAD_MINUTES = listOf(15, 30, 45, 60)
private const val DEFAULT_LEAD_MINUTES = 15
// How far ahead a one-time ride can be set: the timetable isn't published much further
private const val MAX_ONCE_DAYS_AHEAD = 30L
private val HH_MM: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

private fun departureOn(time: String, date: LocalDate): LocalDateTime = date.atTime(LocalTime.parse(time))

/** The start times still ahead of a departure */
private fun leadsAhead(departure: LocalDateTime, now: LocalDateTime) = LEAD_MINUTES.filter { departure.minusMinutes(it.toLong()).isAfter(now) }

/** The wanted start time if it's an option, else the earliest one listed; null when none is */
private fun pickLead(options: List<Int>, wanted: Int) = if (wanted in options) wanted else options.lastOrNull()

/** Sets a ride to start (or remind) every week or once (recurring-ride-screen.tsx), as a sheet over the screen that opened it. */
@Composable
fun RecurringRideSheet(
    target: RecurringRideTarget,
    onDismiss: () -> Unit,
    /** After a save, with whether notifications are allowed; the opener tells the rider, as the sheet is gone by then */
    onSaved: (notificationsGranted: Boolean) -> Unit,
    viewModel: RecurringRideViewModel = hiltViewModel(),
) {
    val rides by viewModel.rides.collectAsStateWithLifecycle()
    val sheetState = rememberBottomSheetState(initialValue = SheetValue.Hidden, enabledValues = setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = BetterRailTheme.colors.formSheet) {
        val loaded = rides ?: return@ModalBottomSheet
        RecurringRideContent(target, loaded, viewModel.stations, viewModel, onSaved = onSaved, onDone = {
            scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
        })
    }
}

/** Tells the rider the ride was saved, or that its reminders need notifications (from the screen that opened the sheet). */
suspend fun showRecurringRideSaved(notificationsGranted: Boolean, snackbar: SnackbarHostState, context: Context) {
    if (notificationsGranted) {
        snackbar.showSnackbar(context.getString(R.string.recurringRides_saved))
        return
    }
    val message = "${context.getString(R.string.recurringRides_notificationsOff)} ${context.getString(R.string.recurringRides_notificationsOffMessage)}"
    if (snackbar.showSnackbar(message, context.getString(R.string.settings_title), duration = SnackbarDuration.Long) == SnackbarResult.ActionPerformed) {
        SystemSettings.notifications(context)
    }
}

@Composable
private fun RecurringRideContent(
    target: RecurringRideTarget,
    rides: List<RecurringRide>,
    stations: StationsRepository,
    viewModel: RecurringRideViewModel,
    onSaved: (Boolean) -> Unit,
    onDone: () -> Unit,
) {
    val colors = BetterRailTheme.colors
    val context = LocalContext.current
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val haptics = rememberHaptics()
    // RN's alerts while the sheet is open; a snackbar would draw under the sheet
    var notice by remember { mutableStateOf<Pair<String?, String>?>(null) }
    val scope = rememberCoroutineScope()

    val now = remember { IsraelTime.now() }
    val today = now.toLocalDate()
    val saved = (target as? RecurringRideTarget.Saved)?.let { t -> rides.find { it.id == t.rideId } }
    // Deleting the ride closes the sheet
    if (target is RecurringRideTarget.Saved && saved == null) {
        LaunchedEffect(Unit) { onDone() }
        return
    }
    val route = target as? RecurringRideTarget.FromRoute
    val departureAt = saved?.let { departureOn(it.departureTime, it.date?.let(LocalDate::parse) ?: today) } ?: route!!.departure
    val departureTime = saved?.departureTime ?: departureAt.format(HH_MM)
    val originId = saved?.originId ?: route!!.originId
    val destinationId = saved?.destinationId ?: route!!.destinationId
    // A route searched through a via station keeps it: without it the server could start a different itinerary
    val viaStationId = if (saved != null) saved.viaStationId else route?.viaStationId
    val trip = Trip(originId, destinationId, viaStationId, departureTime)
    val openedDate = saved?.date ?: departureAt.toLocalDate().toString()
    // What the sheet starts from: the saved ride, or the one the route menu shows for this train
    val initial = remember { saved ?: findRecurringRide(rides, trip, openedDate) }

    // A one-time ride runs on a date the rider picks: from today, while today's train is still far enough ahead
    val firstOnceDate = if (leadsAhead(departureOn(departureTime, today), now).isNotEmpty()) today else today.plusDays(1)
    val lastOnceDate = today.plusDays(MAX_ONCE_DAYS_AHEAD)
    // The draft is saveable: after a process death (or the permission prompt's) it's still what the rider picked
    var once by rememberSaveable { mutableStateOf(!initial?.date.isNullOrEmpty()) }
    var onceDate by rememberSaveable {
        val opened = LocalDate.parse(openedDate)
        mutableStateOf(if (!initial?.date.isNullOrEmpty() || !opened.isBefore(firstOnceDate)) opened else firstOnceDate)
    }
    val onceDepartureAt = departureOn(departureTime, onceDate)
    val onceHasTrain by remember(originId, destinationId, viaStationId, onceDepartureAt, once) { viewModel.dateHasTrain(originId, destinationId, onceDepartureAt, viaStationId, once) }
        .collectAsStateWithLifecycle(null)
    // The ride a save replaces follows what's picked, so a trip never gets two rides of a kind on one date
    val editing = saved ?: rideToSaveOver(rides, trip, if (once) onceDate.toString() else null)

    var days by rememberSaveable(stateSaver = IntListSaver) {
        val weekday = departureAt.toLocalDate().weekdayIndex()
        // A weekend ride is likely a one-day habit; a weekday one, the workweek
        mutableStateOf(initial?.days?.takeIf { it.isNotEmpty() } ?: if (weekday in WORKWEEK) WORKWEEK else listOf(weekday))
    }
    var leadMinutes by rememberSaveable { mutableStateOf(initial?.leadMinutes ?: DEFAULT_LEAD_MINUTES) }
    val leadOptions = if (once) leadsAhead(onceDepartureAt, now) else LEAD_MINUTES
    val lead = pickLead(leadOptions, leadMinutes)

    // Weekdays without a train at this time can't be picked
    val availability by remember(originId, destinationId, viaStationId, departureTime) { viewModel.dayAvailability(originId, destinationId, departureTime, viaStationId) }
        .collectAsStateWithLifecycle(emptyList())
    var touchedDays by rememberSaveable { mutableStateOf(false) }
    // A new ride starts without them, unless the rider already changed the days
    LaunchedEffect(availability) {
        if (initial?.days?.isNotEmpty() == true || touchedDays || availability.isEmpty()) return@LaunchedEffect
        days = days.filter { availability.getOrNull(it) != false }
    }

    var showDatePicker by rememberSaveable { mutableStateOf(false) }
    var showRemove by rememberSaveable { mutableStateOf(false) }
    var leadMenu by remember { mutableStateOf(false) }

    val origin = stations[originId.toString()]
    val destination = stations[destinationId.toString()]

    fun finishSave(granted: Boolean) {
        // The sheet may have stayed open past the start time it shows, so check it against the clock now
        val startLead = if (once) pickLead(leadsAhead(onceDepartureAt, IsraelTime.now()), leadMinutes) else leadMinutes
        if (startLead == null) {
            notice = null to context.getString(R.string.recurringRides_tooLate)
            return
        }
        val ride = RecurringRide(
            id = editing?.id ?: UUID.randomUUID().toString(),
            originId = originId,
            destinationId = destinationId,
            viaStationId = viaStationId,
            departureTime = departureTime,
            days = if (once) emptyList() else days,
            date = if (once) onceDate.toString() else null,
            leadMinutes = startLead,
            mode = "auto",
            // Saving changes doesn't resume a paused ride
            enabled = editing?.enabled ?: true,
            skipDates = if (once) emptyList() else editing?.skipDates.orEmpty(),
        )
        viewModel.save(ride)
        Analytics.track(
            if (editing != null) "recurring_ride_updated" else "recurring_ride_created",
            mapOf("days" to (if (once) 0 else days.size), "leadMinutes" to startLead, "once" to once),
        )
        haptics.perform(HapticFeedbackType.Confirm)
        onSaved(granted)
        onDone()
    }

    val requestNotifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted -> finishSave(granted) }
    val save = save@{
        // A one-time ride whose train left no longer takes a place
        val active = rides.filterNot { isPastOneTimeRide(it) }
        if (editing == null && active.size >= MAX_RECURRING_RIDES) {
            notice = null to context.getString(R.string.recurringRides_limitReached, MAX_RECURRING_RIDES)
            return@save
        }
        val granted = NotificationManagerCompat.from(context).areNotificationsEnabled()
        if (!granted && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) requestNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        else finishSave(granted)
    }

    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 16.dp).padding(top = 8.dp, bottom = 24.dp),
    ) {
        Text(stringResource(R.string.recurringRides_title), style = BetterRailTheme.skin.heading(24f), color = colors.text, modifier = Modifier.padding(bottom = 12.dp))
        // The rule follows the stations and departure time, not today's train, so no train number or arrival
        TripHero(
            originName = origin?.name(language).orEmpty(),
            destinationName = destination?.name(language).orEmpty(),
            imageUri = origin?.imageUri,
            departureTime = DateFormatting.time(departureAt, twelveHour),
            modifier = Modifier.padding(bottom = 12.dp),
        )

        if (saved == null) {
            FrequencyPicker(once) { value ->
                haptics.perform(HapticFeedbackType.SegmentTick)
                once = value
            }
        }

        if (once) {
            SettingsGroup {
                PickerRow(stringResource(R.string.recurringRides_date), rideDateShort(onceDate.toString(), language), onClick = { showDatePicker = true })
            }
        } else {
            SettingsGroupTitle(stringResource(R.string.recurringRides_days))
            Row(Modifier.fillMaxWidth().padding(bottom = 20.dp, top = 4.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                WEEKDAYS.forEach { day ->
                    val unavailable = availability.getOrNull(day) == false
                    DayToggle(
                        label = weekdayName(day, language),
                        fullName = weekdayFullName(day, language),
                        selected = day in days,
                        unavailable = unavailable,
                    ) {
                        touchedDays = true
                        haptics.perform(HapticFeedbackType.SegmentTick)
                        if (unavailable) {
                            // A saved ride's day that lost its train can still be turned off
                            days = days - day
                            notice = context.getString(R.string.recurringRides_dayUnavailableTitle, weekdayFullName(day, language)) to
                                context.getString(R.string.recurringRides_dayUnavailableMessage, DateFormatting.clockTime(departureTime, twelveHour))
                        } else {
                            days = if (day in days) days - day else (days + day).sorted()
                        }
                    }
                }
            }
        }

        SettingsGroup {
            PickerRow(stringResource(R.string.recurringRides_remindMe), leadTimeLabel(context, lead ?: leadMinutes), onClick = { leadMenu = true }) {
                // The menu hangs from the value, at the row's end, as the RN picker
                DropdownMenu(expanded = leadMenu, onDismissRequest = { leadMenu = false }) {
                    (if (lead == null) listOf(leadMinutes) else leadOptions).forEach { minutes ->
                        DropdownMenuItem(
                            text = { Text(leadTimeLabel(context, minutes)) },
                            trailingIcon = if (minutes == (lead ?: leadMinutes)) ({ Text("✓") }) else null,
                            onClick = {
                                leadMenu = false
                                leadMinutes = minutes
                            },
                        )
                    }
                }
            }
        }

        Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp).padding(bottom = 16.dp), contentAlignment = Alignment.Center) {
            val (summary, strong) = when {
                once && onceHasTrain == false -> stringResource(R.string.recurringRides_noTrainOnDate, DateFormatting.clockTime(departureTime, twelveHour)) to true
                once -> stringResource(R.string.recurringRides_onceNote) to false
                days.isNotEmpty() -> stringResource(R.string.recurringRides_skipNote) to false
                else -> stringResource(R.string.recurringRides_chooseDay) to true
            }
            Text(
                summary,
                style = BetterRailTheme.skin.label(if (strong) 15f else 13f, if (strong) FontWeight.SemiBold else FontWeight.Normal),
                color = colors.text,
                textAlign = TextAlign.Center,
                modifier = Modifier.alpha(if (strong) 1f else 0.6f),
            )
        }

        PrimaryButton(
            title = stringResource(if (editing != null) R.string.recurringRides_update else R.string.recurringRides_save),
            onClick = save,
            enabled = if (once) onceHasTrain != false && lead != null else days.isNotEmpty(),
        )

        if (editing != null) {
            TextButton(onClick = { showRemove = true }, modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) {
                Text(stringResource(R.string.recurringRides_remove), style = BetterRailTheme.skin.label(16f), color = colors.destroy)
            }
        }
    }

    notice?.let { (title, message) ->
        AlertDialog(
            onDismissRequest = { notice = null },
            title = title?.let { { Text(it) } },
            text = { Text(message) },
            confirmButton = { TextButton(onClick = { notice = null }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
    if (showDatePicker) {
        RideDatePicker(onceDate, minOf(onceDate, firstOnceDate), maxOf(onceDate, lastOnceDate), onPick = { onceDate = it }, onDismiss = { showDatePicker = false })
    }
    if (showRemove && editing != null) {
        AlertDialog(
            onDismissRequest = { showRemove = false },
            title = { Text(stringResource(R.string.recurringRides_removeConfirm)) },
            confirmButton = {
                TextButton(onClick = {
                    showRemove = false
                    viewModel.remove(editing.id)
                    Analytics.track("recurring_ride_removed")
                    onDone()
                }) { Text(stringResource(R.string.common_delete), color = colors.destroy) }
            },
            dismissButton = { TextButton(onClick = { showRemove = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

/** Weekly / Once as a connected button group. */
@Composable
private fun FrequencyPicker(once: Boolean, onChange: (Boolean) -> Unit) {
    val colors = BetterRailTheme.colors
    Row(Modifier.fillMaxWidth().padding(bottom = 16.dp), horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)) {
        listOf(false to R.string.recurringRides_weekly, true to R.string.recurringRides_once).forEachIndexed { index, (value, label) ->
            ToggleButton(
                checked = once == value,
                onCheckedChange = { if (it) onChange(value) },
                shapes = if (index == 0) ButtonGroupDefaults.connectedLeadingButtonShapes() else ButtonGroupDefaults.connectedTrailingButtonShapes(),
                colors = ToggleButtonDefaults.colors(
                    containerColor = colors.secondaryBackground,
                    contentColor = colors.text,
                    checkedContainerColor = colors.primary,
                    checkedContentColor = colors.whiteText,
                ),
                modifier = Modifier.weight(1f),
            ) {
                Text(stringResource(label), style = BetterRailTheme.skin.label(15f, FontWeight.Medium))
            }
        }
    }
}

@Composable
private fun DayToggle(label: String, fullName: String, selected: Boolean, unavailable: Boolean, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    ToggleButton(
        checked = selected,
        onCheckedChange = { onClick() },
        shapes = ToggleButtonShapes(CircleShape, CircleShape, CircleShape),
        colors = ToggleButtonDefaults.colors(
            containerColor = colors.secondaryBackground,
            contentColor = colors.text,
            checkedContainerColor = colors.primary,
            checkedContentColor = colors.whiteText,
        ),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp),
        // Still tappable when unavailable, to explain why
        modifier = Modifier.size(42.dp).alpha(if (unavailable) 0.35f else 1f).semantics { contentDescription = fullName },
    ) {
        Text(
            label,
            style = BetterRailTheme.skin.label(15f, FontWeight.Medium).copy(textDecoration = if (unavailable) TextDecoration.LineThrough else null),
            maxLines = 1,
        )
    }
}

/** A settings row whose value opens a picker: the label, then the value in the accent color and a ▾. */
@Composable
private fun PickerRow(label: String, value: String, onClick: () -> Unit, menu: @Composable () -> Unit = {}) {
    val colors = BetterRailTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(onClick = onClick).padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = BetterRailTheme.skin.label(16.5f), color = colors.text, modifier = Modifier.weight(1f).padding(end = 8.dp))
        Box {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(value, style = BetterRailTheme.skin.label(16f), color = colors.accentText)
                Text(" ▾", color = colors.dim)
            }
            menu()
        }
    }
}

/** The M3 date picker, limited to the dates a one-time ride can run on. */
@Composable
private fun RideDatePicker(value: LocalDate, min: LocalDate, max: LocalDate, onPick: (LocalDate) -> Unit, onDismiss: () -> Unit) {
    fun LocalDate.utcMillis() = atStartOfDay().toInstant(ZoneOffset.UTC).toEpochMilli()
    val state = rememberDatePickerState(
        initialSelectedDateMillis = value.utcMillis(),
        yearRange = min.year..max.year,
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis in min.utcMillis()..max.utcMillis()
        },
    )
    DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(onClick = {
                state.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
                onDismiss()
            }) { Text(stringResource(R.string.common_ok)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.common_cancel)) } },
    ) {
        DatePicker(state)
    }
}

private val IntListSaver = Saver<List<Int>, IntArray>(save = { it.toIntArray() }, restore = { it.toList() })
