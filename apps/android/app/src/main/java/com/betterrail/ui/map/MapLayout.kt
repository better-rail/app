package com.betterrail.ui.map

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.navigation3.runtime.NavKey
import com.betterrail.ui.components.FloatingDropdownMenu
import com.betterrail.ui.components.FloatingMenuItem
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.ride.StartRideButton
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.delay

/** Whether the window has room for the map beside the card: a tablet or an unfolded foldable, not a phone in landscape */
@Composable
fun isMapWindow(): Boolean {
    val size = LocalWindowInfo.current.containerSize
    return with(LocalDensity.current) { isMapWindow(size.width.toDp(), size.height.toDp()) }
}

private fun isMapWindow(width: Dp, height: Dp) = width >= 600.dp && height >= 480.dp

/**
 * About a phone's width, so the planner and the route list keep their phone layout beside the map. In a narrower
 * window it gives up some of that, down to a small phone's, to leave the map [MapMinRoom].
 */
private fun cardWidth(windowWidth: Dp) = (windowWidth - CardMargin - MapMinRoom).coerceIn(CardMinWidth, CardMaxWidth)

private val CardMaxWidth = 400.dp
private val CardMinWidth = 340.dp
private val MapMinRoom = 260.dp
private val CardMargin = 12.dp
private val CardCorner = 28.dp

/** Beside a card that leaves the map less than this, the credit can't share the map's foot with Start Ride */
private val MapRoomForCreditBesideRide = 420.dp

/**
 * The app's layout root. In a wide window the map fills it and the app floats over it in a card that stays where it
 * is: about a phone's width on the start edge, as tall as the window. On a phone there is no map and [content] fills
 * the window. (iOS: MapRoot in RootView.swift)
 *
 * [top] is the back stack's topmost route screen, which the map draws. While the card has a page of the service status, the
 * map is [statusMap] instead, over the other for it to be there again after.
 */
@Composable
fun MapLayout(state: MapLayoutState, top: NavKey?, statusMap: (@Composable (MapInsets) -> Unit)?, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    val window = LocalWindowInfo.current.containerSize
    val windowWidth = with(density) { window.width.toDp() }
    val isMap = with(density) { isMapWindow(windowWidth, window.height.toDp()) }
    val cardWidth = cardWidth(windowWidth)
    val statusTop = WindowInsets.statusBars.getTop(density)
    val navigationBottom = WindowInsets.navigationBars.getBottom(density)
    // The card stops short of the status bar, which stays over the map
    val topMargin = statusTop + with(density) { 8.dp.roundToPx() }
    val cardHeight = (window.height - topMargin).coerceAtLeast(0)

    SideEffect { state.showsStrip = isMap }

    Box(Modifier.fillMaxSize()) {
        if (isMap) {
            val coveredSide = with(density) { (CardMargin + cardWidth).roundToPx() }
            val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
            // What the map shows keeps clear of the strip over it and Start Ride under it
            val barRoom = with(density) { 60.dp.roundToPx() }
            val insets = MapInsets(
                left = if (isRtl) 0 else coveredSide,
                top = statusTop + barRoom,
                right = if (isRtl) coveredSide else 0,
                bottom = navigationBottom + if (state.startRide != null) barRoom else 0,
            )
            RouteMapPane(top = top, layout = state, insets = insets, modifier = Modifier.fillMaxSize())
            // Kept while it fades out
            var shownStatusMap by remember { mutableStateOf(statusMap) }
            if (statusMap != null) shownStatusMap = statusMap
            AnimatedVisibility(statusMap != null, enter = EnterTransition.None, exit = fadeOut()) { shownStatusMap?.invoke(insets) }
            val foot = with(density) { navigationBottom.toDp() }
            MapStrip(state.actions, Modifier.align(Alignment.TopEnd).padding(top = with(density) { statusTop.toDp() } + 8.dp, end = CardMargin))
            MapCredit(Modifier.align(Alignment.BottomStart).padding(start = CardMargin + cardWidth + 8.dp, end = 8.dp, bottom = foot + 6.dp))
            // In a narrow map the credit takes the map's foot, and Start Ride stands over it
            val creditRoom = if (windowWidth - CardMargin - cardWidth < MapRoomForCreditBesideRide) 24.dp else 0.dp
            MapStartRide(state.startRide, Modifier.align(Alignment.BottomEnd).padding(end = 16.dp, bottom = foot + 16.dp + creditRoom))
        }
        CompositionLocalProvider(LocalMapLayout provides state.takeIf { isMap }) {
            Box(if (isMap) cardModifier(cardWidth, with(density) { cardHeight.toDp() }) else Modifier.fillMaxSize()) { content() }
        }
    }
}

@Composable
private fun BoxScope.cardModifier(width: Dp, height: Dp): Modifier {
    val shape = RoundedCornerShape(topStart = CardCorner, topEnd = CardCorner)
    return Modifier
        .align(Alignment.BottomStart)
        .padding(start = CardMargin)
        .width(width)
        .height(height)
        .shadow(16.dp, shape)
        .clip(shape)
        .background(BetterRailTheme.colors.background)
        // A shadow doesn't show on the dark map: a faint edge sets the card off it
        .border(Dp.Hairline, BetterRailTheme.colors.text.copy(alpha = 0.12f), shape)
        // The card never reaches under the status bar, so the screens in it leave no room for one
        .consumeWindowInsets(WindowInsets.statusBars)
        // A touch on the card that no control takes stops here, and doesn't move the map under it
        .pointerInput(Unit) {}
}

/** The screen's actions in a capsule over the map's top corner, across from the card (iOS: the Duo's side strip) */
@Composable
private fun MapStrip(actions: List<BarAction>, modifier: Modifier) {
    val colors = BetterRailTheme.colors
    // Kept while they fade out
    var shown by remember { mutableStateOf(actions) }
    if (actions.isNotEmpty()) shown = actions
    AnimatedVisibility(actions.isNotEmpty(), modifier, enter = fadeIn(), exit = fadeOut()) {
        Surface(shape = RoundedCornerShape(50), color = colors.secondaryBackground, shadowElevation = 6.dp) {
            Row(Modifier.padding(horizontal = 4.dp)) { shown.forEach { StripButton(it) } }
        }
    }
}

@Composable
private fun StripButton(action: BarAction) {
    val colors = BetterRailTheme.colors
    var open by remember(action.id) { mutableStateOf(false) }
    val tint = colors.text.copy(alpha = if (action.enabled) 1f else 0.4f)
    Box {
        IconButton(onClick = { if (action.menu.isEmpty()) action.onClick() else open = true }, enabled = action.enabled) {
            when {
                action.icon != null -> Icon(action.icon, contentDescription = action.title, tint = tint)
                action.iconRes != null -> TintedIcon(action.iconRes, tint, 24.dp, contentDescription = action.title)
            }
        }
        if (action.menu.isNotEmpty()) {
            FloatingDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                action.menu.forEach { item ->
                    FloatingMenuItem(
                        label = item.title,
                        icon = item.icon,
                        iconRes = item.iconRes,
                        enabled = item.enabled,
                        onClick = {
                            open = false
                            item.onClick()
                        },
                    )
                }
            }
        }
    }
}

/** Start Ride over the map's bottom corner, with why it's off in a note over it after a tap */
@Composable
private fun MapStartRide(startRide: StripStartRide?, modifier: Modifier) {
    val colors = BetterRailTheme.colors
    var shown by remember { mutableStateOf(startRide) }
    if (startRide != null) shown = startRide
    var note by remember { mutableStateOf<String?>(null) }
    var noteText by remember { mutableStateOf("") }
    LaunchedEffect(startRide?.routeId) { note = null }
    LaunchedEffect(note) {
        if (note == null) return@LaunchedEffect
        delay(4_000)
        note = null
    }
    AnimatedVisibility(startRide != null, modifier, enter = fadeIn(), exit = fadeOut()) {
        val ride = shown ?: return@AnimatedVisibility
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            // Springs up out of the button and slips back into it
            AnimatedVisibility(
                note != null,
                enter = scaleIn(spring(dampingRatio = 0.7f, stiffness = 500f), initialScale = 0.2f, transformOrigin = TransformOrigin(1f, 1f)) + fadeIn(),
                exit = scaleOut(targetScale = 0.2f, transformOrigin = TransformOrigin(1f, 1f)) + fadeOut(),
            ) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = colors.secondaryBackground,
                    shadowElevation = 6.dp,
                    modifier = Modifier.widthIn(max = 240.dp).clickable { note = null },
                ) {
                    Text(noteText, style = BetterRailTheme.skin.label(14f), color = colors.text, modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp))
                }
            }
            StartRideButton(
                loading = ride.loading,
                enabled = ride.enabled,
                onClick = ride.onStart,
                onDisabledClick = {
                    // A second tap closes the note
                    if (note != null) {
                        note = null
                    } else {
                        ride.onDisabledTap()?.let {
                            noteText = it
                            note = it
                        }
                    }
                },
            )
        }
    }
}

/** The map and the track lines come from OpenStreetMap, whose license asks for this credit wherever they're shown */
@Composable
internal fun MapCredit(modifier: Modifier) {
    val colors = BetterRailTheme.colors
    val uriHandler = LocalUriHandler.current
    Text(
        "© OpenStreetMap · OpenMapTiles · OpenFreeMap",
        // Names in Latin letters, in this order in every language
        style = BetterRailTheme.skin.label(10f).copy(textDirection = TextDirection.Ltr),
        color = colors.label,
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(colors.secondaryBackground.copy(alpha = 0.8f))
            .clickable { uriHandler.openUri("https://www.openstreetmap.org/copyright") }
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}
