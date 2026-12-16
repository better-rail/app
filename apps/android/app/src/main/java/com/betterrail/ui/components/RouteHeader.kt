package com.betterrail.ui.components

import androidx.compose.animation.SharedTransitionScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.TopAppBarScrollBehavior
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import kotlin.math.roundToInt
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Density
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Spacer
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
private const val BAR_BOTTOM_PADDING = 8

/** The header shrinks to its bar as the content scrolls down, and comes back on any scroll up (Android's enterAlways). */
@Composable
fun rememberRouteHeaderScrollBehavior(canScroll: () -> Boolean): TopAppBarScrollBehavior {
    val state = rememberTopAppBarState()
    // A collapsed header can always come back, even once the taller viewport no longer scrolls
    return TopAppBarDefaults.enterAlwaysScrollBehavior(state, canScroll = { state.heightOffset < 0f || canScroll() })
}

/**
 * The origin's photo with the route's station pills overlapping its bottom edge (route-details-header.tsx).
 * The photo and pills are shared elements, so they hold still while the list and details screens swap.
 * With [scrollBehavior] (connected to the content's nested scroll) it collapses to a pinned bar titled with the route.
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
    scrollBehavior: TopAppBarScrollBehavior? = null,
    actions: @Composable RowScope.() -> Unit = {},
) {
    val sharedKey = "route-header-${origin?.id}-${destination?.id}"
    val density = LocalDensity.current
    val photoHeight = if (activeRide) ACTIVE_RIDE_PHOTO_HEIGHT else PHOTO_HEIGHT
    val state = scrollBehavior?.state
    val fraction = { state?.collapsedFraction ?: 0f }
    // Recomposes only when crossing these, not on every scrolled pixel
    val pillsShown by remember(state) { derivedStateOf { fraction() < 0.3f } }
    val titleShown by remember(state) { derivedStateOf { fraction() > 0.7f } }
    // Only a fully open header pairs with the other screen's; a collapsed one comes and goes with its screen
    val shared by remember(state) { derivedStateOf { fraction() == 0f } }
    Layout(
        modifier = modifier.fillMaxWidth(),
        content = {
            Box(Modifier.fillMaxWidth().clipToBounds().then(if (shared) Modifier.sharedHeaderPart("$sharedKey-photo") else Modifier)) {
                // Full height whatever the box shows, moving at half the scroll speed
                AsyncImage(
                    model = origin?.imageUri,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxWidth()
                        .wrapContentHeight(Alignment.Top, unbounded = true)
                        .height(photoHeight.dp)
                        .graphicsLayer { translationY = (state?.heightOffset ?: 0f) / 2 }
                        .background(Color(0xFF333333)),
                )
                Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Black.copy(alpha = 0.05f)))))
                // Darkens the collapsed strip so the title reads over any photo
                Box(Modifier.matchParentSize().graphicsLayer { alpha = fraction() }.background(Color.Black.copy(alpha = 0.4f)))
            }
            Row(
                Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 4.dp).headerOverlay(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onBack) {
                    if (activeRide) Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.common_close), tint = Color.White)
                    else Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(NavigateUpLabel), tint = HeaderGlyph)
                }
                RouteTitle(
                    origin = origin,
                    destination = destination,
                    language = language,
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 4.dp)
                        .graphicsLayer { alpha = ((fraction() - 0.6f) / 0.4f).coerceIn(0f, 1f) }
                        .then(if (titleShown) Modifier else Modifier.clearAndSetSemantics { }),
                )
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), content = actions)
            }
            StationPills(
                origin = origin,
                destination = destination,
                language = language,
                editable = editable && pillsShown,
                onOriginClick = onOriginClick,
                onDestinationClick = onDestinationClick,
                onSwap = onSwap,
                modifier = Modifier
                    .padding(horizontal = 12.dp)
                    .zIndex(5f)
                    .graphicsLayer { alpha = 1f - (fraction() / 0.6f).coerceIn(0f, 1f) }
                    .then(if (pillsShown) Modifier else Modifier.clearAndSetSemantics { })
                    .then(if (shared) Modifier.sharedHeaderPart("$sharedKey-stations") else Modifier),
            )
        },
    ) { measurables, constraints ->
        val loose = constraints.copy(minHeight = 0)
        val offset = state?.heightOffset?.roundToInt() ?: 0
        val photoPx = with(density) { photoHeight.dp.roundToPx() }
        val bar = measurables[1].measure(loose)
        val pills = measurables[2].measure(loose)
        val collapsedPx = bar.height + with(density) { BAR_BOTTOM_PADDING.dp.roundToPx() }
        // The photo's bottom edge moves with the scroll, carrying the pills, and stops at the bar
        val photo = measurables[0].measure(Constraints.fixed(constraints.maxWidth, (photoPx + offset).coerceIn(collapsedPx, photoPx)))
        val pillsTop = with(density) { (photoHeight - PILLS_OVERLAP).dp.roundToPx() } + offset
        // RN: `top: -20, marginBottom: -30` plus the screens' 12dp bottom margin
        val expandedPx = photoPx + pills.height + with(density) { (PILLS_MARGIN_BOTTOM - PILLS_PULL_UP).dp.roundToPx() }
        if (state != null) {
            val limit = (collapsedPx - expandedPx).toFloat()
            if (state.heightOffsetLimit != limit) state.heightOffsetLimit = limit
        }
        layout(constraints.maxWidth, (expandedPx + offset).coerceAtLeast(collapsedPx)) {
            photo.place(0, 0)
            pills.place(0, pillsTop)
            bar.place(0, 0)
        }
    }
}

/**
 * "Origin → Destination" in the collapsed bar; the arrow follows the layout direction. Names too long for the bar
 * give way to their cities, unless both stations are in the same one. When even the cities don't fit (a narrow phone
 * or a large font), each station gets a line of its own.
 */
@Composable
private fun RouteTitle(origin: Station?, destination: Station?, language: AppLanguage, modifier: Modifier) {
    // The default font size at most, as the bar's height and the icons beside it are fixed: a larger font would only
    // trade whole names for cut ones, and the title would change size from one route to the next
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale = minOf(density.fontScale, 1f))) {
        RouteTitleContent(origin, destination, language, modifier)
    }
}

@Composable
private fun RouteTitleContent(origin: Station?, destination: Station?, language: AppLanguage, modifier: Modifier) {
    val style = BetterRailTheme.skin.subheading(17f, FontWeight.SemiBold)
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    BoxWithConstraints(modifier, contentAlignment = Alignment.CenterStart) {
        val full = origin?.name(language).orEmpty() to destination?.name(language).orEmpty()
        val cities = origin?.cityName(language).orEmpty() to destination?.cityName(language).orEmpty()
        val available = constraints.maxWidth - with(density) { (ARROW_SIZE + 2 * ARROW_PADDING).dp.roundToPx() }
        val (fullFits, citiesFit) = remember(full, cities, style, available) {
            val width = { text: String -> measurer.measure(text, style, maxLines = 1, softWrap = false).size.width }
            (width(full.first) + width(full.second) <= available) to (width(cities.first) + width(cities.second) <= available)
        }
        if (!fullFits && !citiesFit && cities.first != cities.second) {
            StackedRouteTitle(full, cities)
            return@BoxWithConstraints
        }
        val showsFull = fullFits || cities.first == cities.second
        val (from, to) = if (showsFull) full else cities
        // Names that fit take what they need, so the shorter one doesn't leave half the row empty while the other is cut;
        // names that don't (one city's full names) keep half each, so neither disappears
        val fits = if (showsFull) fullFits else citiesFit
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(from, style = style, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            Icon(
                Icons.AutoMirrored.Filled.ArrowForward,
                contentDescription = null,
                tint = Color.White,
                modifier = Modifier.padding(horizontal = ARROW_PADDING.dp).size(ARROW_SIZE.dp),
            )
            Text(to, style = style, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = if (fits) Modifier else Modifier.weight(1f, fill = false))
        }
    }
}

/**
 * Origin over destination, as the app draws a route: a ring, a line, then a dot. A name too long even for a line of its
 * own gives way to its city, and a shadow keeps the text clear over any photo. The two lines fit the bar's height
 * without growing it or pulling the eye from the list.
 */
@Composable
private fun StackedRouteTitle(full: Pair<String, String>, cities: Pair<String, String>) {
    val shadow = Shadow(Color.Black.copy(alpha = 0.6f), Offset(0f, 1f), blurRadius = 6f)
    val style = BetterRailTheme.skin.subheading(14f, FontWeight.SemiBold).copy(lineHeight = 18.sp, shadow = shadow)
    val marker = 8.dp
    val connector = Color.White.copy(alpha = 0.6f)
    @Composable
    fun line(name: String, city: String, dot: Modifier) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(marker).then(dot))
            Spacer(Modifier.width(8.dp))
            var fits by remember(name) { mutableStateOf(true) }
            Text(
                if (fits) name else city, style = style, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                onTextLayout = { if (fits && it.hasVisualOverflow) fits = false },
            )
        }
    }
    // Read as one title: "Be'er Sheva - Center, Bat Yam - Yoseftal"
    Layout(
        modifier = Modifier.semantics(mergeDescendants = true) {},
        content = {
            line(full.first, cities.first, Modifier.border(1.5.dp, Color.White, CircleShape))
            line(full.second, cities.second, Modifier.background(Color.White, CircleShape))
            Box(Modifier.background(connector))
        },
    ) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val top = measurables[0].measure(loose)
        val bottom = measurables[1].measure(loose)
        val markerPx = marker.roundToPx()
        // From the ring's bottom edge to the dot's top edge, a pixel into each so no seam shows
        val from = (top.height + markerPx) / 2 - 1
        val to = top.height + (bottom.height - markerPx) / 2 + 1
        val lineWidth = 1.5.dp.roundToPx().coerceAtLeast(1)
        val line = measurables[2].measure(Constraints.fixed(lineWidth, (to - from).coerceAtLeast(0)))
        layout(maxOf(top.width, bottom.width), top.height + bottom.height) {
            top.placeRelative(0, 0)
            bottom.placeRelative(0, top.height)
            line.placeRelative((markerPx - lineWidth) / 2, from)
        }
    }
}

private const val ARROW_SIZE = 18
private const val ARROW_PADDING = 6

/** The station's city: its curated short name, else what comes before the dash ("Tel Aviv - HaShalom" → "Tel Aviv"). */
private fun Station.cityName(language: AppLanguage): String =
    shortName(language) ?: name(language).split(" - ", " – ").first().trim()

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
                    TintedIcon(Icons.AutoMirrored.Filled.ArrowForward, colors.whiteText, 20.dp)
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
