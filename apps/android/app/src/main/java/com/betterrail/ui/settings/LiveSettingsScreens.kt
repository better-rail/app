package com.betterrail.ui.settings

import com.betterrail.ui.uppercaseInApp
import com.betterrail.data.telemetry.Analytics

import android.content.Context
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.StartOffset
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.alarm.ArrivalAlarmSound
import com.betterrail.alarm.ArrivalAlarmSoundPreview
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.recurring.isPastOneTimeRide
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.EnableAlarmResult
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.ui.components.ArrowCircle
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.SettingRow
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.SettingsGroupTitle
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.recurring.RecurringRideSheet
import com.betterrail.ui.recurring.RecurringRideTarget
import com.betterrail.ui.recurring.showRecurringRideSaved
import com.betterrail.ui.recurring.RecurringRideViewModel
import com.betterrail.ui.recurring.WEEKDAYS
import com.betterrail.ui.recurring.leadTimeLabel
import com.betterrail.ui.recurring.rideDateLabel
import com.betterrail.ui.recurring.rideDateShort
import com.betterrail.ui.recurring.weekdayFullName
import com.betterrail.ui.recurring.weekdayName
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.Heebo
import com.betterrail.ui.use12HourClock
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

/** Better Rail Live settings: the recurring rides first, then the alarm sound (settings-live-screen.tsx). */
@Composable
fun LiveSettingsScreen(onBack: () -> Unit, onAlarmSound: () -> Unit, viewModel: RecurringRideViewModel = hiltViewModel()) {
    val colors = BetterRailTheme.colors
    val all by viewModel.rides.collectAsStateWithLifecycle()
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    // A one-time ride whose train left is done: hidden right away, and dropped from the store when the screen opens
    LaunchedEffect(Unit) { viewModel.pruneExpired() }
    val rides = all?.filterNot { isPastOneTimeRide(it) }

    SettingsScaffold(stringResource(R.string.settings_live), onBack) {
        SettingsGroupTitle(stringResource(R.string.recurringRides_settingsTitle))
        when {
            rides == null -> Unit
            rides.isEmpty() -> EmptyRides()
            else -> {
                rides.forEach { ride ->
                    RecurringRideCard(ride, viewModel.stations, onClick = { editing = ride.id }, onToggle = { viewModel.setEnabled(ride.id, it) })
                }
                Text(
                    stringResource(R.string.recurringRides_settingsDescription),
                    style = BetterRailTheme.skin.label(13f),
                    color = colors.text.copy(alpha = 0.6f),
                    modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 16.dp),
                )
            }
        }
        SettingsGroup(Modifier.padding(top = 16.dp)) {
            SettingRow(stringResource(R.string.alarmSound_settingsRow), icon = "⏰", chevron = true, onClick = onAlarmSound)
        }
    }

    val snackbar = LocalSnackbarHostState.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    editing?.let { id ->
        RecurringRideSheet(
            RecurringRideTarget.Saved(id),
            onDismiss = { editing = null },
            onSaved = { granted -> scope.launch { showRecurringRideSaved(granted, snackbar, context) } },
        )
    }
}

/** A faded outline of a ride card, then how to add one. */
@Composable
private fun EmptyRides() {
    val colors = BetterRailTheme.colors
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).padding(top = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(
            Modifier
                .fillMaxWidth()
                .padding(bottom = 20.dp)
                .alpha(0.45f)
                .clearAndSetSemantics { }
                .dashedBorder(colors.label)
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    GhostBar(0.62f, 14.dp)
                    GhostBar(0.44f, 11.dp)
                }
                Box(Modifier.size(51.dp, 31.dp).alpha(0.35f).background(colors.label, RoundedCornerShape(15.5.dp)))
            }
            Box(Modifier.padding(top = 8.dp)) { GhostBar(0.34f, 30.dp) }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                WEEKDAYS.forEach { day ->
                    Box(Modifier.size(14.dp, 8.dp).alpha(if (day < 5) 0.9f else 0.25f).background(if (day < 5) colors.primary else colors.label, RoundedCornerShape(4.dp)))
                }
            }
        }
        Text(stringResource(R.string.recurringRides_emptyTitle), style = BetterRailTheme.skin.subheading(18f, FontWeight.Bold), color = colors.text, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 8.dp))
        Text(
            stringResource(R.string.recurringRides_emptyBody),
            style = BetterRailTheme.skin.label(15f).copy(lineHeight = 21.sp),
            color = colors.text.copy(alpha = 0.6f),
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 300.dp),
        )
    }
}

@Composable
private fun GhostBar(fraction: Float, height: androidx.compose.ui.unit.Dp) {
    Box(Modifier.fillMaxWidth(fraction).height(height).alpha(0.5f).background(BetterRailTheme.colors.label, RoundedCornerShape(6.dp)))
}

/** The ghost card's outline: RN's dashed 1.5 dp border. */
private fun Modifier.dashedBorder(color: Color) = drawBehind {
    val stroke = 1.5.dp.toPx()
    drawRoundRect(
        color = color,
        topLeft = Offset(stroke / 2, stroke / 2),
        size = Size(size.width - stroke, size.height - stroke),
        cornerRadius = CornerRadius(16.dp.toPx()),
        style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()))),
    )
}

private val CardShadow = Shadow(Color.Black.copy(alpha = 0.9f), Offset(1f, 1f), 6f)

/** Like an alarm: tapping the card edits the ride, the switch pauses it. Deleting is in the editor. */
@Composable
private fun RecurringRideCard(ride: RecurringRide, stations: StationsRepository, onClick: () -> Unit, onToggle: (Boolean) -> Unit) {
    val language = currentLanguage()
    val twelveHour = use12HourClock()
    val context = LocalContext.current
    val origin = stations[ride.originId.toString()]
    val destination = stations[ride.destinationId.toString()]
    val shape = RoundedCornerShape(16.dp)
    val paused = if (ride.enabled) 1f else 0.5f
    val editHint = stringResource(R.string.recurringRides_editHint)
    fun text(size: Float, weight: FontWeight, color: Color = Color.White, shadow: Boolean = true) =
        TextStyle(fontFamily = Heebo, fontSize = size.sp, fontWeight = weight, color = color, shadow = if (shadow) CardShadow else null)

    Box(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 16.dp)
            .clip(shape)
            .background(Color(0xFF16181D))
            .border(1.dp, Color.White.copy(alpha = 0.12f), shape)
            .clickable(onClickLabel = editHint, onClick = onClick),
    ) {
        // Styled after the schedule widget: the origin's photo under a dark overlay
        AsyncImage(origin?.imageUri, null, contentScale = ContentScale.Crop, modifier = Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = if (ride.enabled) 0.7f else 0.85f)))
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f).alpha(paused)) {
                    Text(origin?.name(language).orEmpty(), style = text(17f, FontWeight.Bold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Row(Modifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        ArrowCircle(16.dp, 12.dp)
                        Text(destination?.name(language).orEmpty(), style = text(14.5f, FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                val switchLabel = stringResource(R.string.recurringRides_title)
                Switch(
                    checked = ride.enabled,
                    onCheckedChange = onToggle,
                    modifier = Modifier.semantics { contentDescription = switchLabel },
                    colors = SwitchDefaults.colors(checkedTrackColor = BetterRailTheme.colors.primary, checkedThumbColor = Color.White),
                )
            }
            Column(Modifier.alpha(paused)) {
                Text(stringResource(R.string.routes_departure).uppercaseInApp(), style = text(11f, FontWeight.Bold, Color(0xFFFF9999)).copy(letterSpacing = 0.5.sp))
                Text(DateFormatting.clockTime(ride.departureTime, twelveHour), style = text(34f, FontWeight.Bold).copy(lineHeight = 40.sp))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    val meta = text(12f, FontWeight.Bold, Color(0xFFB6B9BA))
                    val date = ride.date
                    if (!date.isNullOrEmpty()) {
                        Text(rideDateShort(date, language), style = meta, maxLines = 1, modifier = Modifier.semantics { contentDescription = rideDateLabel(date, language) })
                    } else {
                        val days = ride.days.joinToString(", ") { weekdayFullName(it, language) }
                        Row(Modifier.clearAndSetSemantics { contentDescription = days }, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                            WEEKDAYS.forEach { day ->
                                Text(weekdayName(day, language), style = text(12f, FontWeight.Bold, if (day in ride.days) Color.White else Color.White.copy(alpha = 0.3f), shadow = false))
                            }
                        }
                    }
                    Text("‧", style = meta, modifier = Modifier.clearAndSetSemantics { })
                    Text(leadTimeLabel(context, ride.leadMinutes), style = meta, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@HiltViewModel
class AlarmSoundViewModel @Inject constructor(
    private val userData: UserDataRepository,
    private val alarms: ArrivalAlarms,
) : ViewModel() {
    val selected: StateFlow<String?> = userData.settings.map { it.arrivalAlarmSound }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    /** Saves the sound, then gives a set alarm the new sound; false when the alarm couldn't take it. */
    fun choose(sound: String, onFailed: () -> Unit) = viewModelScope.launch {
        if (sound != selected.value) Analytics.track("arrival_alarm_sound_changed", mapOf("sound" to sound))
        userData.updateSettings { it.copy(arrivalAlarmSound = sound) }
        if (alarms.applySound() == EnableAlarmResult.Failed) onFailed()
    }
}

/** Picks what the arrival alarm rings with. Each tap plays the sound once; tapping the one playing stops it. */
@Composable
fun AlarmSoundScreen(onBack: () -> Unit, viewModel: AlarmSoundViewModel = hiltViewModel()) {
    val selected by viewModel.selected.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val haptics = rememberHaptics()
    val snackbar = LocalSnackbarHostState.current
    val scope = rememberCoroutineScope()
    val previews = rememberPreviews(context)
    val playing = stringResource(R.string.alarmSound_playing)

    SettingsScaffold(stringResource(R.string.alarmSound_title), onBack) {
        SettingsGroup {
            ARRIVAL_ALARM_SOUNDS.forEach { sound ->
                val isPlaying = previews.preview?.let { it.playing && it.sound == sound } == true
                Row(Modifier.semantics { if (isPlaying) stateDescription = playing }, verticalAlignment = Alignment.CenterVertically) {
                    SettingRow(
                        title = stringResource(soundName(sound)),
                        checkmark = selected == sound,
                        modifier = Modifier.weight(1f),
                        accessory = if (isPlaying) ({ PlayingIndicator() }) else null,
                        onClick = {
                            haptics.perform(HapticFeedbackType.SegmentTick)
                            if (previews.preview?.sound == sound && selected == sound) {
                                previews.stop()
                            } else {
                                previews.play(sound)
                                viewModel.choose(sound) { scope.launch { snackbar.showSnackbar(context.getString(R.string.ride_alarmFailed)) } }
                            }
                        },
                    )
                }
            }
        }
    }
}

private fun soundName(sound: String) = when (sound) {
    "road" -> R.string.alarmSound_names_road
    "wedding" -> R.string.alarmSound_names_wedding
    "sleepy" -> R.string.alarmSound_names_sleepy
    "snooze" -> R.string.alarmSound_names_snooze
    "morning" -> R.string.alarmSound_names_morning
    "cancan" -> R.string.alarmSound_names_cancan
    "squeaky" -> R.string.alarmSound_names_squeaky
    else -> R.string.alarmSound_names_default
}

/** The sound previewing, if any; it stops when the screen leaves or the app goes to the background. */
private class Previews(private val context: Context) {
    var preview by mutableStateOf<AlarmSoundPreview?>(null)
        private set

    private fun dispatch(action: PreviewAction) {
        preview = reducePreview(preview, action)
    }

    fun play(sound: String) {
        val id = ++lastPreviewId
        dispatch(PreviewAction.Play(sound, id))
        ArrivalAlarmSoundPreview.play(context, ArrivalAlarmSound.fromId(sound), onEnded = { dispatch(PreviewAction.Ended(id)) }) { isPlaying ->
            dispatch(PreviewAction.Started(id, isPlaying))
        }
    }

    fun stop() {
        dispatch(PreviewAction.Stop)
        ArrivalAlarmSoundPreview.stop()
    }

    companion object {
        // Shared across visits, so a preview's end that arrives late can't match a new one
        var lastPreviewId = 0
    }
}

@Composable
private fun rememberPreviews(context: Context): Previews {
    val previews = remember { Previews(context.applicationContext) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { previews.stop() }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { previews.stop() } }
    return previews
}

/** A small equalizer showing a sound is playing; decorative, as the row tells screen readers. */
@Composable
private fun PlayingIndicator() {
    val color = BetterRailTheme.colors.accentText
    val transition = rememberInfiniteTransition(label = "playing")
    val bars = listOf(Triple(0.35f, 0, 420), Triple(0.5f, 160, 340), Triple(0.25f, 80, 480))
    Row(Modifier.height(14.dp).padding(end = 4.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
        bars.forEach { (low, delay, duration) ->
            val scale by transition.animateFloat(
                initialValue = low,
                targetValue = 1f,
                animationSpec = infiniteRepeatable(tween(duration), RepeatMode.Reverse, StartOffset(delay)),
                label = "bar",
            )
            Box(
                Modifier.width(3.dp).fillMaxHeight()
                    .graphicsLayer { scaleY = scale; transformOrigin = TransformOrigin(0.5f, 1f) }
                    .background(color, RoundedCornerShape(1.5.dp)),
            )
        }
    }
}
