package com.betterrail.ui.traininfo

import android.app.Activity
import androidx.activity.compose.PredictiveBackHandler
import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import com.betterrail.R
import com.betterrail.data.routes.CarShape
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.TrainCar
import com.betterrail.data.routes.cars
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.trainpictures.TrainPicture
import com.betterrail.ui.components.isPhoneInLandscape
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.RouteLineColors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.floor

/** The train a rider opened from its station's card, and its way there and back. */
@Stable
class TrainViewerState internal constructor(open: Int?, cars: Map<Int, Int>, private val scope: CoroutineScope) {
    /** The open train's number, until it's back on its card */
    var trainNumber by mutableStateOf(open)
        private set

    /** 0 on the card, 1 open */
    internal val progress = Animatable(if (open == null) 0f else 1f)
    private val cards = mutableMapOf<Int, LayoutCoordinates>()

    /** The car each train was left at, by train number: the card has that one, and the train opens at it */
    private val cars = mutableStateMapOf<Int, Int>().apply { putAll(cars) }
    private var closing = false

    internal fun car(number: Int): Int? = cars[number]

    internal fun lookAt(car: Int) {
        val number = trainNumber ?: return
        // On its way back it keeps the car it left with, even if a fling still runs
        if (!closing) cars[number] = car
    }

    fun open(number: Int) {
        if (trainNumber != null) return
        trainNumber = number
        closing = false
        Analytics.track("train_viewer_opened")
        scope.launch {
            progress.snapTo(0f)
            // The viewer's first frame takes longer than the rest: the train sets off after it instead of skipping ahead
            repeat(2) { withFrameNanos {} }
            progress.animateTo(1f, tween(650, easing = Travel))
        }
    }

    fun close() {
        closing = true
        scope.launch {
            progress.animateTo(0f, tween(480, easing = FastOutSlowInEasing))
            trainNumber = null
        }
    }

    /** Back to the trip at once: the train can't be shown */
    internal fun drop() {
        trainNumber = null
    }

    internal fun reopen() {
        scope.launch { progress.animateTo(1f, tween(250)) }
    }

    /** Marks the train's picture on its card, which the viewer takes the train from */
    fun card(number: Int): Modifier = Modifier.onGloballyPositioned { cards[number] = it }

    fun hasCard(number: Int) = cards[number]?.isAttached == true

    internal fun cardIn(viewer: LayoutCoordinates?, number: Int): Rect? {
        val card = cards[number]?.takeIf { it.isAttached } ?: return null
        if (viewer?.isAttached != true) return null
        return viewer.localBoundingBoxOf(card, clipBounds = false).takeIf { it.width > 0 }
    }

    internal companion object {
        /** The open train's number or 0, then the numbers and cars of the ones looked at */
        fun saver(scope: CoroutineScope) = listSaver<TrainViewerState, Int>(
            save = { state -> listOf(state.trainNumber ?: 0) + state.cars.flatMap { (number, car) -> listOf(number, car) } },
            restore = { saved -> TrainViewerState(saved[0].takeIf { it > 0 }, saved.drop(1).chunked(2).associate { (number, car) -> number to car }, scope) },
        )
    }
}

/** The place in [cars] of the one on the train's card: the car the rider last looked at, at first the front one with passengers */
internal fun TrainViewerState?.carIn(cars: List<TrainCar>, number: Int): Int =
    this?.car(number)?.takeIf { it in cars.indices } ?: cars.indexOfFirst { it.wagon != null }.coerceAtLeast(0)

@Composable
fun rememberTrainViewerState(): TrainViewerState {
    val scope = rememberCoroutineScope()
    return rememberSaveable(saver = TrainViewerState.saver(scope)) { TrainViewerState(null, emptyMap(), scope) }
}

/**
 * The open train over the whole screen, to look through car by car. The car on the station's card grows into place, the others
 * rolling in and coupling to it, and the car the rider closes it at goes back to the card.
 */
@Composable
fun TrainViewer(state: TrainViewerState, trains: List<Train>, stations: StationsRepository, pictures: Map<String, TrainPicture>) {
    val number = state.trainNumber ?: return
    // Kept as it was, should a refresh drop its cars
    var shown by remember(number) { mutableStateOf<Train?>(null) }
    val latest = trains.firstOrNull { it.trainNumber == number && it.cars.isNotEmpty() }
    if (latest != null && latest != shown) shown = latest
    val train = shown?.takeIf { it.isIn(pictures) }
    if (train == null) {
        // Left open while the language turned it around, and those pictures aren't here yet, or its cars are no longer listed
        LaunchedEffect(state) { state.drop() }
        return
    }
    val cars = remember(train) { train.cars }

    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    val direction = LocalLayoutDirection.current
    // It travels the way the text reads, as on the card and in the header
    val runsLeft = direction == LayoutDirection.Rtl
    val pager = rememberPagerState(remember(number) { state.carIn(cars, number) }) { cars.size }
    val images = rememberImages(remember(train) { train.art() }, remember(number) { CarArt.of(cars[state.carIn(cars, number)]) }, pictures)
    var viewer by remember { mutableStateOf<LayoutCoordinates?>(null) }
    var rails by remember { mutableFloatStateOf(0f) }

    PredictiveBackHandler { gesture ->
        try {
            gesture.collect { state.progress.snapTo(1f - it.progress * 0.3f) }
            state.close()
        } catch (e: CancellationException) {
            state.reopen()
            throw e
        }
    }
    LaunchedEffect(pager) { snapshotFlow { pager.currentPage }.collect(state::lookAt) }
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.drop(1).collect { haptics.perform(HapticFeedbackType.SegmentTick) }
    }
    if (LocalMapLayout.current == null) DarkStatusIcons(!colors.isDark)

    val title = stringResource(R.string.serviceStatus_trainNumber, number.toString())
    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .testTag("train-viewer")
            .semantics {
                isTraversalGroup = true
                // TalkBack says it when the train opens
                paneTitle = title
            }
            .onGloballyPositioned { viewer = it }
            // Nothing under it takes the touches
            .pointerInput(Unit) {},
    ) {
        // A phone in landscape has no height for the car's details under the train, so they're beside the title
        val beside = isPhoneInLandscape()
        // The app's label grey is for white pages: it's too faint on the sky, and just so on the ground
        val onSky = if (colors.isDark) colors.label else Daylight.LabelOnSky
        val onGround = if (colors.isDark) colors.label else Daylight.LabelOnGround
        // A car fits the screen with the ends of its neighbours
        val metre = minOf(maxWidth * 0.88f / 26f, if (beside) maxHeight * 0.2f / CarArt.Top else 20.dp)
        Canvas(Modifier.fillMaxSize()) {
            val progress = state.progress.value
            val scale = metre.toPx()
            val focus = cars.focus(pager.currentPage + pager.currentPageOffsetFraction) * scale
            val open = TrainPlace(scale, if (runsLeft) size.width / 2 - focus else size.width / 2 + focus, rails)
            val onCard = state.carIn(cars, number)
            val card = state.cardIn(viewer, number)?.let {
                val art = CarArt.of(cars[onCard])
                TrainPlace.onCard(it, art, pictures.getValue(art.picture), cars[onCard].start, runsLeft)
            }
            val place = card?.towards(open, progress) ?: open
            val shown = (progress * 2.5f).coerceAtMost(1f)
            if (colors.isDark) {
                drawRect(colors.secondaryBackground, alpha = shown)
                drawRect(RouteLineColors.idleLine(true), Offset(0f, place.rails), Size(size.width, 2.dp.toPx()), alpha = progress * progress)
            } else {
                drawDaylight(place.rails, shown)
            }
            // From the last car, as each one's end hides behind the car ahead
            val joined = ((progress - 0.1f) / 0.4f).coerceIn(0f, 1f)
            for (index in cars.indices.reversed()) {
                val art = CarArt.of(cars[index])
                // The others close up on the card's car on the way
                val start = cars[index].start + (1f - progress) * (1f - progress) * (index - onCard) * 9f
                fun draw(art: CarArt, alpha: Float) = images[art]?.let { drawCar(pictures.getValue(art.picture), it, place, start, runsLeft, alpha) }
                draw(art, if (index == onCard && card != null) 1f else joined)
                if (index > 0 && art.hasBellows) draw(CarArt.DesiroBellows, joined)
            }
        }
        Column(Modifier.fillMaxSize().graphicsLayer { alpha = ((state.progress.value - 0.45f) / 0.55f).coerceIn(0f, 1f) }.safeDrawingPadding()) {
            if (!beside) {
                CloseButton(state::close)
                Title(train, stations, onSky)
            }
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                val height = metre * CarArt.Top
                // The train stands above the middle, with its car's details under it
                val above = if (beside) (maxHeight - height - 4.dp).coerceAtLeast(0.dp) else ((maxHeight - height - 240.dp) / 2).coerceIn(20.dp, 140.dp)
                val titleWidth = maxWidth * 0.45f
                Spacer(Modifier.padding(top = above + height).onGloballyPositioned { spot -> viewer?.takeIf { it.isAttached }?.let { rails = it.localPositionOf(spot, Offset.Zero).y } })
                // The train's back is ahead of a swipe, against the way the text reads
                CompositionLocalProvider(LocalLayoutDirection provides direction.opposite) {
                    HorizontalPager(pager, Modifier.fillMaxSize(), key = { cars[it].wagon?.position ?: 0 }) { page ->
                        CompositionLocalProvider(LocalLayoutDirection provides direction) {
                            val place = if (beside) {
                                Modifier.fadesInPlace(pager, page, runsLeft).fillMaxSize().padding(start = titleWidth, bottom = height + 8.dp)
                            } else {
                                Modifier.fillMaxSize().padding(top = above + height + 12.dp)
                            }
                            CarDetails(cars, page, beside, if (beside) onSky else onGround, place)
                        }
                    }
                }
                if (beside) {
                    Row(Modifier.width(titleWidth).padding(bottom = height + 8.dp).verticalScroll(rememberScrollState())) {
                        CloseButton(state::close)
                        Title(train, stations, onSky, Modifier.padding(top = 8.dp))
                    }
                }
            }
            WholeTrain(cars, pager, heading = remember(train) { trainHeading(train, stations) }, onGround, direction)
        }
    }
}

/** Light mode's setting: a white train is lost on a white page, so it stands on the ground under a daytime sky. */
private object Daylight {
    // Darkest at the top as a sky is, and still dark enough behind the train for its white roof to stand out
    val Sky = arrayOf(0f to Color(0xFF7EA9D6), 0.46f to Color(0xFF96BCE0), 0.84f to Color(0xFFA9CAE7), 1f to Color(0xFFB3D1EB))
    val Ground = arrayOf(0f to Color(0xFFE7ECF2), 0.18f to Color(0xFFEEF1F6), 1f to Color(0xFFF1F4F8))
    val Rail = Color(0xFF677B93)
    val Shadow = Color(0xFF182A42)
    val LabelOnSky = Color(0xFF263A4F)
    val LabelOnGround = Color(0xFF52606F)
}

/** The sky down to the [rails], the ground under them and the train's shadow on both */
private fun DrawScope.drawDaylight(rails: Float, alpha: Float) {
    fun band(top: Float, bottom: Float, vararg stops: Pair<Float, Color>) {
        if (bottom > top) drawRect(Brush.verticalGradient(*stops, startY = top, endY = bottom), Offset(0f, top), Size(size.width, bottom - top), alpha)
    }
    fun shade(alpha: Float) = Daylight.Shadow.copy(alpha = alpha)
    val dp = 1.dp.toPx()
    band(0f, rails, *Daylight.Sky)
    band(rails, size.height, *Daylight.Ground)
    // Under the cars, behind their wheels
    band(rails - 9 * dp, rails, 0f to shade(0f), 1f to shade(0.15f))
    drawRect(Daylight.Rail, Offset(0f, rails), Size(size.width, 2 * dp), alpha)
    band(rails + 2 * dp, rails + 7 * dp, 0f to shade(0.2f), 1f to shade(0.05f))
    band(rails + 2 * dp, rails + 24 * dp, 0f to shade(0.09f), 0.45f to shade(0.03f), 1f to shade(0f))
}

/** A page that stays where it is as the pager moves, giving way to the next one: beside the title, it would slide over it */
private fun Modifier.fadesInPlace(pager: PagerState, page: Int, forward: Boolean) = graphicsLayer {
    val away = pager.currentPage - page + pager.currentPageOffsetFraction
    translationX = if (forward) away * size.width else -away * size.width
    alpha = (1f - 2f * abs(away)).coerceAtLeast(0f)
}

@Composable
private fun CloseButton(onClick: () -> Unit) {
    IconButton(onClick, Modifier.padding(start = 4.dp, top = 4.dp)) {
        Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.common_close), tint = BetterRailTheme.colors.text)
    }
}

@Composable
private fun Title(train: Train, stations: StationsRepository, label: Color, modifier: Modifier = Modifier) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val lastStop = train.lastStopStationId?.let { stations[it.toString()]?.name(currentLanguage()) }
    val counts = listOfNotNull(
        train.composition?.cars?.takeIf { it > 0 }?.let { stringResource(R.string.routeDetails_carsCount, it.toString()) },
        train.composition?.seats?.takeIf { it > 0 }?.let { stringResource(R.string.routeDetails_seatsCount, it.toString()) },
    )
    Column(modifier.padding(horizontal = 20.dp).semantics(mergeDescendants = true) { heading() }) {
        Text(stringResource(R.string.serviceStatus_trainNumber, train.trainNumber.toString()), style = skin.heading(28f), color = colors.text)
        if (lastStop != null) Text(stringResource(R.string.common_toStationName, lastStop), style = skin.subheading(17f, FontWeight.Medium), color = colors.text)
        if (counts.isNotEmpty()) Text(counts.joinToString(" · "), style = skin.label(15f), color = label, modifier = Modifier.padding(top = 4.dp))
    }
}

@Composable
private fun CarDetails(cars: List<TrainCar>, page: Int, factsInRows: Boolean, label: Color, modifier: Modifier) {
    val car = cars[page]
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    // Between two sets coupled nose to nose
    val closedTo = when {
        car.shape != CarShape.DesiroCab -> null
        car.turned -> (page + 2).takeIf { it <= cars.size }
        else -> page.takeIf { it > 0 }
    }
    Column(modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp).semantics(mergeDescendants = true) {}) {
        Text(carName(car, cars), style = skin.subheading(22f), color = colors.text)
        val end = when {
            page == 0 -> R.string.trainViewer_front
            page == cars.lastIndex -> R.string.trainViewer_end
            cars[page - 1].wagon == null || cars[page + 1].wagon == null -> R.string.trainViewer_nextToLocomotive
            else -> null
        }
        if (end != null) Text(stringResource(end), style = skin.label(15f), color = label)
        // The rest is about a car's passengers
        val wagon = car.wagon ?: return@Column
        Spacer(Modifier.height(12.dp))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(24.dp), maxItemsInEachRow = if (factsInRows) Int.MAX_VALUE else 1) {
            if (wagon.accessible) Fact(R.drawable.symbol_accessible, stringResource(R.string.routeDetails_wheelchairAccessible), stands = true)
            if (wagon.bicycle) Fact(R.drawable.symbol_bike, stringResource(R.string.routeDetails_bicyclesAllowed), stands = true)
            Fact(R.drawable.symbol_stairs, stringResource(if (car.shape.isSingleDeck) R.string.trainViewer_singleDeck else R.string.trainViewer_doubleDeck))
            if (closedTo != null) Fact(R.drawable.symbol_block, stringResource(R.string.trainViewer_noWayThrough, closedTo))
        }
    }
}

/** "Car 2 of 8", as counted from the front without the locomotive */
@Composable
private fun carName(car: TrainCar, cars: List<TrainCar>): String {
    if (car.wagon == null) return stringResource(R.string.trainViewer_locomotive)
    val coaches = cars.filter { it.wagon != null }
    return stringResource(R.string.trainViewer_carOfCars, coaches.indexOf(car) + 1, coaches.size)
}

@Composable
private fun Fact(@DrawableRes icon: Int, text: String, stands: Boolean = false) {
    val colors = BetterRailTheme.colors
    Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(36.dp).background(if (stands) colors.primary else colors.text.copy(alpha = 0.08f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(painterResource(icon), contentDescription = null, tint = if (stands) Color.White else colors.text, modifier = Modifier.size(20.dp))
        }
        Text(text, style = BetterRailTheme.skin.label(16f), color = colors.text)
    }
}

/** All the cars in a strip, with where the wheelchair and bicycle ones are and which ends point north and south; a tap goes to a car. */
@Composable
private fun WholeTrain(cars: List<TrainCar>, pager: PagerState, heading: Char?, label: Color, direction: LayoutDirection) {
    val colors = BetterRailTheme.colors
    val scope = rememberCoroutineScope()
    CompositionLocalProvider(LocalLayoutDirection provides direction.opposite) {
        Column(Modifier.padding(horizontal = 20.dp).padding(top = 8.dp, bottom = 12.dp)) {
            Row(Modifier.fillMaxWidth()) {
                cars.forEachIndexed { index, car ->
                    if (index > 0) Spacer(Modifier.width(if (car.shape == CarShape.DesiroCab && !car.turned) 6.dp else 2.dp))
                    val near = { (1f - abs(pager.currentPage + pager.currentPageOffsetFraction - index)).coerceIn(0f, 1f) }
                    val facts = listOfNotNull(
                        carName(car, cars),
                        stringResource(R.string.routeDetails_wheelchairAccessible).takeIf { car.wagon?.accessible == true },
                        stringResource(R.string.routeDetails_bicyclesAllowed).takeIf { car.wagon?.bicycle == true },
                    )
                    Box(
                        Modifier
                            .weight(if (car.wagon == null) 0.67f else 1f)
                            .height(48.dp)
                            .clickable(remember { MutableInteractionSource() }, indication = null, role = Role.Tab) { scope.launch { pager.travelTo(index) } }
                            .semantics {
                                contentDescription = facts.joinToString()
                                selected = pager.settledPage == index
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        val nose = 14.dp
                        val shape = RoundedCornerShape(
                            topStart = if (car.cabAhead) nose else 3.dp,
                            topEnd = if (car.cabBehind) nose else 3.dp,
                            bottomStart = 3.dp,
                            bottomEnd = 3.dp,
                        )
                        val idle = colors.text.copy(alpha = 0.14f)
                        Row(
                            Modifier.fillMaxWidth().height(26.dp).clip(shape).drawBehind { drawRect(lerp(idle, colors.primary, near())) },
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val tint = if (near() > 0.5f) Color.White else colors.text
                            if (car.wagon?.accessible == true) Icon(painterResource(R.drawable.symbol_accessible), null, Modifier.size(16.dp), tint)
                            if (car.wagon?.bicycle == true) Icon(painterResource(R.drawable.symbol_bike), null, Modifier.size(16.dp), tint)
                        }
                    }
                }
            }
            if (heading != null) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    val ends = listOf(R.string.trainViewer_northEnd, R.string.trainViewer_southEnd)
                    // The front, at the start here, points where the train is going
                    for (end in if (heading == 'N') ends else ends.reversed()) Text(stringResource(end), style = BetterRailTheme.skin.label(13f), color = label)
                }
            }
        }
    }
}

/** Past every car on the way, where the pager's own animation skips most of a long one */
private suspend fun PagerState.travelTo(page: Int) {
    val cars = page - (currentPage + currentPageOffsetFraction)
    val distance = cars * (layoutInfo.pageSize + layoutInfo.pageSpacing)
    scroll {
        var travelled = 0f
        animate(0f, distance, animationSpec = tween((320 + 60 * abs(cars)).toInt(), easing = FastOutSlowInEasing)) { value, _ -> travelled += scrollBy(value - travelled) }
    }
    scrollToPage(page)
}

/** Metres from the train's front to the middle of the car at [page], or between two of them mid-swipe */
private fun List<TrainCar>.focus(page: Float): Float {
    val index = floor(page).toInt().coerceIn(indices)
    val next = (index + 1).coerceAtMost(lastIndex)
    return this[index].center + (this[next].center - this[index].center) * (page - index).coerceIn(0f, 1f)
}

/** The cars' decoded pictures: [first], which the card has on screen, right away and the others once ready. */
@Composable
private fun rememberImages(arts: Set<CarArt>, first: CarArt, pictures: Map<String, TrainPicture>): Map<CarArt, ImageBitmap> {
    val images = remember(pictures) { mutableStateMapOf<CarArt, ImageBitmap>().apply { pictures.getValue(first.picture).decode()?.let { put(first, it) } } }
    LaunchedEffect(images, arts) {
        for (art in arts - images.keys) withContext(Dispatchers.Default) { pictures.getValue(art.picture).decode() }?.let { images[art] = it }
    }
    return images
}

/** The screen under it keeps its status icons light, over the station's photo */
@Composable
private fun DarkStatusIcons(dark: Boolean) {
    val view = LocalView.current
    DisposableEffect(view, dark) {
        val window = (view.context as? Activity)?.window
        val bars = window?.let { WindowCompat.getInsetsController(it, view) }
        val before = bars?.isAppearanceLightStatusBars
        if (dark) bars?.isAppearanceLightStatusBars = true
        onDispose { if (before != null) bars.isAppearanceLightStatusBars = before }
    }
}

private val LayoutDirection.opposite get() = if (this == LayoutDirection.Rtl) LayoutDirection.Ltr else LayoutDirection.Rtl

private val Travel = CubicBezierEasing(0.3f, 0f, 0.1f, 1f)
