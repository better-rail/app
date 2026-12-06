package com.betterrail.ui.components

import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.navigation3.ui.LocalNavAnimatedContentScope
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The root SharedTransitionLayout, so the route list and route details can share their header. */
val LocalSharedTransitionScope = compositionLocalOf<SharedTransitionScope?> { null }

val HeaderGlyph = Color(0xE6D3D3D3)

/** The app has no "Back" string of its own; AppCompat's "Navigate up" is translated into all four languages. */
val NavigateUpLabel = androidx.appcompat.R.string.abc_action_bar_up_description

/** Pairs this element with the same key on the other screen while NavDisplay transitions between them. */
@Composable
fun Modifier.sharedHeaderPart(key: String): Modifier {
    val shared = LocalSharedTransitionScope.current ?: return this
    val animated = LocalNavAnimatedContentScope.current
    return with(shared) {
        this@sharedHeaderPart.sharedElement(rememberSharedContentState(key), animated)
    }
}

/** Header buttons ride above the sliding screens and fade in/out instead of sliding with them. */
@Composable
fun Modifier.headerOverlay(): Modifier {
    val shared = LocalSharedTransitionScope.current ?: return this
    val animated = LocalNavAnimatedContentScope.current
    return with(shared) {
        with(animated) {
            this@headerOverlay
                .renderInSharedTransitionScopeOverlay(zIndexInOverlay = 2f)
                .animateEnterExit(enter = fadeIn(tween(220)), exit = fadeOut(tween(120)))
        }
    }
}

private const val PHOTO_HEIGHT = 200
private const val ACTIVE_RIDE_PHOTO_HEIGHT = 155
private const val PILLS_OVERLAP = 20
private const val PILLS_PULL_UP = 30
private const val PILLS_MARGIN_BOTTOM = 12

/**
 * The origin's photo with the route's station pills overlapping its bottom edge (route-details-header.tsx).
 * The photo and pills are shared elements, so they hold still while the list and details screens swap.
 */
@Composable
fun RouteHeader(
    origin: Station?,
    destination: Station?,
    language: AppLanguage,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    editable: Boolean = false,
    onOriginClick: () -> Unit = {},
    onDestinationClick: () -> Unit = {},
    onSwap: () -> Unit = {},
    /** The active ride: a shorter photo and a close button instead of back */
    activeRide: Boolean = false,
    actions: @Composable RowScope.() -> Unit = {},
) {
    val sharedKey = "route-header-${origin?.id}-${destination?.id}"
    val density = LocalDensity.current
    val photoHeight = if (activeRide) ACTIVE_RIDE_PHOTO_HEIGHT else PHOTO_HEIGHT
    Layout(
        modifier = modifier.fillMaxWidth(),
        content = {
            Box(Modifier.fillMaxWidth().height(photoHeight.dp).sharedHeaderPart("$sharedKey-photo")) {
                AsyncImage(
                    model = origin?.imageUri,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize().background(Color(0xFF333333)),
                )
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Black.copy(alpha = 0.05f)))))
            }
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 4.dp).headerOverlay(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onBack) {
                    if (activeRide) Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.common_close), tint = Color.White)
                    else Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(NavigateUpLabel), tint = HeaderGlyph)
                }
                Box(Modifier.weight(1f))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), content = actions)
            }
            StationPills(
                origin = origin,
                destination = destination,
                language = language,
                editable = editable,
                onOriginClick = onOriginClick,
                onDestinationClick = onDestinationClick,
                onSwap = onSwap,
                modifier = Modifier.padding(horizontal = 12.dp).zIndex(5f).sharedHeaderPart("$sharedKey-stations"),
            )
        },
    ) { measurables, constraints ->
        val loose = constraints.copy(minHeight = 0)
        val photo = measurables[0].measure(loose)
        val bar = measurables[1].measure(loose)
        val pills = measurables[2].measure(loose)
        val pillsTop = with(density) { (photoHeight - PILLS_OVERLAP).dp.roundToPx() }
        // RN: `top: -20, marginBottom: -30` plus the screens' 12dp bottom margin
        val height = photo.height + pills.height + with(density) { (PILLS_MARGIN_BOTTOM - PILLS_PULL_UP).dp.roundToPx() }
        layout(constraints.maxWidth, height) {
            photo.place(0, 0)
            pills.place(0, pillsTop)
            bar.place(0, 0)
        }
    }
}

@Composable
private fun StationPills(
    origin: Station?,
    destination: Station?,
    language: AppLanguage,
    editable: Boolean,
    onOriginClick: () -> Unit,
    onDestinationClick: () -> Unit,
    onSwap: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    val scope = rememberCoroutineScope()
    val pillScale = remember { Animatable(1f) }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val originLabel = stringResource(R.string.plan_origin)
    val destinationLabel = stringResource(R.string.plan_destination)
    val switchLabel = stringResource(R.string.plan_switchStations)
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            StationPill(origin, language, editable, onOriginClick, Modifier.weight(1f).graphicsLayer { scaleX = pillScale.value; scaleY = pillScale.value }
                .semantics { contentDescription = "$originLabel: ${origin?.name(language).orEmpty()}" })
            StationPill(destination, language, editable, onDestinationClick, Modifier.weight(1f).graphicsLayer { scaleX = pillScale.value; scaleY = pillScale.value }
                .semantics { contentDescription = "$destinationLabel: ${destination?.name(language).orEmpty()}" })
        }
        val swap = {
            scope.launch {
                pillScale.animateTo(0.94f, tween(175))
                pillScale.animateTo(1f, tween(175))
            }
            scope.launch {
                delay(50)
                onSwap()
            }
            Unit
        }
        // It sits between the station pills, which would take a near miss
        WideTapTarget(34.dp, onClick = swap, enabled = editable) {
            Surface(
                onClick = swap,
                enabled = editable,
                shape = CircleShape,
                color = colors.secondary,
                shadowElevation = 3.dp,
                modifier = Modifier.size(34.dp).semantics { contentDescription = switchLabel },
            ) {
                Box(contentAlignment = Alignment.Center) {
                    TintedIcon(R.drawable.ic_arrow_left, colors.whiteText, 15.dp, Modifier.rotate(if (rtl) 0f else 180f))
                }
            }
        }
    }
}

@Composable
private fun StationPill(station: Station?, language: AppLanguage, editable: Boolean, onClick: () -> Unit, modifier: Modifier) {
    val colors = BetterRailTheme.colors
    val name = station?.name(language).orEmpty()
    val shortName = station?.shortName(language)
    // Shows the short name when the full one would wrap, as RouteStationNameButton measures it
    var fullNameFits by remember(name) { mutableStateOf(true) }
    val shape = RoundedCornerShape(25.dp)
    Box(
        modifier
            .shadow(if (colors.isDark) 0.dp else 3.dp, shape)
            .background(colors.secondaryLighter, shape)
            .pressScale(if (editable) onClick else null)
            .padding(8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = if (fullNameFits || shortName == null) name else shortName,
            style = BetterRailTheme.skin.subheading(14f, FontWeight.SemiBold),
            color = colors.text.copy(alpha = 0.8f),
            textAlign = TextAlign.Center,
            maxLines = if (shortName == null) Int.MAX_VALUE else 1,
            onTextLayout = { if (shortName != null && it.hasVisualOverflow) fullNameFits = false },
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
