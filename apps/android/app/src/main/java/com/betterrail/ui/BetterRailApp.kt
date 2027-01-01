package com.betterrail.ui

import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.PathEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import android.app.Activity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.zIndex
import androidx.core.view.WindowCompat
import com.betterrail.ui.theme.BetterRailTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.MutableState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.unit.IntOffset
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.NavBackStack
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.runtime.rememberDecoratedNavEntries
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.scene.SceneStrategy
import androidx.navigation3.scene.SinglePaneSceneStrategy
import androidx.navigation3.ui.NavDisplay
import androidx.navigationevent.NavigationEvent
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.LocalPinnedHeaderState
import com.betterrail.ui.components.PinnedHeaderState
import com.betterrail.ui.components.PinnedRouteHeaderOverlay
import com.betterrail.ui.navigation.AppearanceKey
import com.betterrail.ui.navigation.LanguageKey
import com.betterrail.ui.navigation.PlannerKey
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.navigation.RouteListKey
import com.betterrail.ui.navigation.SelectStationKey
import com.betterrail.ui.navigation.SettingsKey
import com.betterrail.ui.planner.PlannerScreen
import com.betterrail.ui.routedetails.RouteDetailsScreen
import com.betterrail.ui.routelist.RouteListScreen
import com.betterrail.ui.selectstation.SelectStationScreen
import com.betterrail.ui.settings.AppearanceScreen
import com.betterrail.ui.settings.LanguageScreen
import com.betterrail.ui.settings.SettingsScreen
import com.betterrail.ui.settings.AlarmSoundScreen
import com.betterrail.ui.settings.LiveSettingsScreen
import com.betterrail.ui.map.LocalMapLayout
import com.betterrail.ui.navigation.ActiveRideKey
import com.betterrail.ui.navigation.AlarmSoundKey
import com.betterrail.ui.navigation.LiveSettingsKey
import com.betterrail.ui.navigation.LineStatusKey
import com.betterrail.ui.navigation.LineTrainKey
import com.betterrail.ui.navigation.NotificationsKey
import com.betterrail.ui.navigation.ServiceStatusKey
import com.betterrail.ui.navigation.ServiceUpdateKey
import com.betterrail.ui.navigation.StationKey
import com.betterrail.ui.navigation.RouteStationsKey
import com.betterrail.ui.status.LineScreen
import com.betterrail.ui.status.LineTrainScreen
import com.betterrail.ui.status.NotificationsScreen
import com.betterrail.ui.status.PhoneStatusMap
import com.betterrail.ui.status.RouteStationsScreen
import com.betterrail.ui.status.ServiceStatusScreen
import com.betterrail.ui.status.ServiceUpdateScreen
import com.betterrail.ui.status.StationScreen
import com.betterrail.ui.status.StatusMapBesideCard
import com.betterrail.ui.status.StatusOverMapStrategy
import com.betterrail.ui.status.StatusSheetState
import com.betterrail.ui.status.routeStationsOverMap
import com.betterrail.ui.status.stationOverMap
import com.betterrail.ui.status.statusOverMap
import com.betterrail.ui.navigation.PendingNavigation
import com.betterrail.ui.map.MapLayout
import com.betterrail.ui.map.MapLayoutState
import com.betterrail.ui.map.isMapWindow
import com.betterrail.ui.navigation.RouteListPlacement
import com.betterrail.ui.navigation.plannerList
import com.betterrail.ui.navigation.listMetadata
import com.betterrail.ui.navigation.moveRouteList
import com.betterrail.ui.navigation.openActiveRide
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.ui.navigation.AboutKey
import com.betterrail.ui.navigation.PrivacyKey
import com.betterrail.ui.navigation.VoucherCodeKey
import com.betterrail.ui.navigation.VoucherOrderKey
import com.betterrail.ui.navigation.VoucherPassengersKey
import com.betterrail.ui.navigation.VoucherTicketKey
import com.betterrail.ui.settings.AboutScreen
import com.betterrail.ui.settings.PrivacyScreen
import com.betterrail.ui.voucher.VoucherCodeScreen
import com.betterrail.ui.voucher.VoucherOrderScreen
import com.betterrail.ui.voucher.VoucherPassengersScreen
import com.betterrail.ui.voucher.VoucherTicketScreen

/** A stable name for crash-report breadcrumbs: class names don't survive R8, and the keys hold stations and numbers. */
private fun NavKey.screenName(): String = when (this) {
    is PlannerKey -> "planner"
    is SelectStationKey -> "select-station"
    is RouteListKey -> "route-list"
    is RouteDetailsKey -> "route-details"
    is ActiveRideKey -> "active-ride"
    is SettingsKey -> "settings"
    is LanguageKey -> "settings/language"
    is AppearanceKey -> "settings/ui-settings"
    is LiveSettingsKey -> "settings/live"
    is AlarmSoundKey -> "settings/alarm-sound"
    is AboutKey -> "settings/about"
    is PrivacyKey -> "settings/privacy"
    is VoucherOrderKey -> "voucher"
    is VoucherCodeKey -> "voucher/code"
    is VoucherPassengersKey -> "voucher/passengers"
    is VoucherTicketKey -> "voucher/ticket"
    is ServiceStatusKey -> "service-status"
    is LineStatusKey -> "service-status/line"
    is LineTrainKey -> "service-status/train"
    is ServiceUpdateKey -> "service-status/update"
    is StationKey -> "station"
    is RouteStationsKey -> "route-stations"
    is NotificationsKey -> "settings/notifications"
    else -> "other"
}

/** Screens RN presents as modals over the main stack (settings, the active ride, the voucher sheet). */
// The station picker too: a link arriving mid-pick replaces it, as RN dismissed its modal picker
private fun NavKey.isModalKey() = isVoucherKey() || this is SelectStationKey || this is ActiveRideKey || this is SettingsKey || this is LanguageKey ||
    this is AppearanceKey || this is LiveSettingsKey || this is AlarmSoundKey || this is AboutKey || this is PrivacyKey || isStatusKey()

/** The Service Status screens and the notifications hub, a modal stack of their own in RN. */
/** The pages on the sheet over the status map */
private fun NavKey?.isStatusMapKey() = isStatusRoot() || this is LineStatusKey || this is LineTrainKey || this is ServiceUpdateKey

/** The ones it opens with, which the others are opened from */
private fun NavKey?.isStatusRoot() = this is ServiceStatusKey || this is RouteStationsKey

private fun NavKey.isStatusKey() = isStatusMapKey() || this is StationKey || this is NotificationsKey

private fun NavKey.isVoucherKey() = this is VoucherOrderKey || this is VoucherCodeKey || this is VoucherPassengersKey || this is VoucherTicketKey

private val emphasized by lazy {
    PathEasing(Path().apply {
        moveTo(0f, 0f)
        cubicTo(0.05f, 0f, 0.133333f, 0.06f, 0.166666f, 0.4f)
        cubicTo(0.208333f, 0.82f, 0.25f, 1f, 1f, 1f)
    })
}
private val emphasizedDecelerate = CubicBezierEasing(0.05f, 0.7f, 0.1f, 1f)
private val emphasizedAccelerate = CubicBezierEasing(0.3f, 0f, 0.8f, 0.15f)

// A brief overlap avoids a blank frame if the user holds a back gesture mid-fade.
internal val screenFadeIn = tween<Float>(150, delayMillis = 50, easing = LinearEasing)
internal val screenFadeOut = tween<Float>(100, easing = LinearEasing)

private fun AnimatedContentTransitionScope<*>.sharedAxis(
    direction: SlideDirection,
    predictive: Boolean = false,
): ContentTransform {
    // NavDisplay seeks the gesture timeline directly, including on short swipes.
    val slide = if (predictive) {
        tween<IntOffset>(200, easing = LinearEasing)
    } else {
        tween<IntOffset>(450, easing = emphasized)
    }
    return slideIntoContainer(direction, slide) { it / 8 } + fadeIn(screenFadeIn) togetherWith
        slideOutOfContainer(direction, slide) { it / 8 } + fadeOut(screenFadeOut)
}

// Gesture edges are physical, even in RTL. Button back follows reading order.
internal fun backDirection(edge: Int) = when (edge) {
    NavigationEvent.EDGE_LEFT -> SlideDirection.Right
    NavigationEvent.EDGE_RIGHT -> SlideDirection.Left
    else -> SlideDirection.End
}

private val slideUp = NavDisplay.transitionSpec {
    slideIntoContainer(SlideDirection.Up, tween(400, easing = emphasizedDecelerate)) { it / 12 } +
        fadeIn(screenFadeIn) togetherWith fadeOut(screenFadeOut)
} + NavDisplay.popTransitionSpec {
    fadeIn(screenFadeIn) togetherWith
        slideOutOfContainer(SlideDirection.Down, tween(200, easing = emphasizedAccelerate)) { it / 12 } +
        fadeOut(tween(150, easing = LinearEasing))
} + NavDisplay.predictivePopTransitionSpec { edge ->
    sharedAxis(backDirection(edge), predictive = true)
}

private fun NavBackStack<NavKey>.replace(old: NavKey, new: NavKey) {
    val index = lastIndexOf(old)
    if (index >= 0) set(index, new)
}

@Composable
fun BetterRailApp(stations: StationsRepository, pendingNavigation: MutableState<PendingNavigation?>) {
    // A link the app was launched with opens in the first frame, over the planner, with no push; the effect below
    // then finds it already on top
    val launchKeys = remember {
        when (val target = pendingNavigation.value) {
            is PendingNavigation.RouteList -> arrayOf(PlannerKey, target.key)
            is PendingNavigation.ActiveRide -> arrayOf(PlannerKey, target.key)
            // RN: a station opened from an alert has the lines' list beneath it to go back to
            is PendingNavigation.Station -> arrayOf(PlannerKey, ServiceStatusKey, target.key)
            null -> arrayOf<NavKey>(PlannerKey)
        }
    }
    val backStack = rememberNavBackStack(*launchKeys)
    // Give Navigation the actual list entry ahead of Find, with its normal saved state and
    // ViewModel. Only the user's navigation is persisted or used for back and deep links.
    var prepared by remember { mutableStateOf<RouteListKey?>(null) }
    val preload = prepared?.takeIf { backStack.last() == PlannerKey }
    val snackbar = remember { SnackbarHostState() }
    // Guarded so a double tap can't push the same screen twice or pop two screens
    val push: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() != key) backStack.add(key) }
    val popFrom: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() == key && backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    val placement = remember { RouteListPlacement() }
    val pinned = remember { PinnedHeaderState() }
    val goBack: () -> Unit = { if (backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    // A station's card opened from a page of the service status is on the sheet over its map (StatusOverMapStrategy), and
    // that of a route's stations always is
    val stationOnSheet = when (val top = backStack.lastOrNull()) {
        is RouteStationsKey -> top.stationId
        is StationKey -> top.stationId.takeIf { backStack.getOrNull(backStack.size - 2).isStatusMapKey() }
        else -> null
    }
    SystemBarIcons(backStack.lastOrNull(), isMapWindow() || stationOnSheet != null, stations)
    // A wide window shows the app in a card over the map, which draws the topmost of these screens' route
    val mapLayout = remember { MapLayoutState() }
    // or the lines of the service status, when that is what the card has
    val mapStatus = backStack.lastOrNull { it is RouteDetailsKey || it is ActiveRideKey || it is RouteListKey || it.isStatusMapKey() }
        ?.takeIf { it.isStatusKey() }
    val statusSheet = rememberSaveable(mapStatus != null, saver = StatusSheetState.saver) { StatusSheetState() }
    // A line tapped on the status map takes the place of the line, train or announced change that is open, and of a station's card
    val openLine: (String) -> Unit = { lineId ->
        statusSheet.lineSelectedOnMap()
        while (backStack.last().let { it is StationKey || (it.isStatusMapKey() && !it.isStatusRoot()) }) backStack.removeAt(backStack.lastIndex)
        push(LineStatusKey(lineId))
    }
    val mapTop = backStack.lastOrNull { it is RouteDetailsKey || it is ActiveRideKey || it is RouteListKey }
    // Closes the whole voucher sheet (every voucher step on top)
    val closeVoucherFlow: () -> Unit = {
        while (backStack.size > 1 && backStack.last().isVoucherKey()) backStack.removeAt(backStack.lastIndex)
    }
    // Crash reports get the screen changes, by destination type only (keys hold stations and phone numbers)
    var lastScreen by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(backStack.lastOrNull()) {
        val screen = backStack.lastOrNull()?.screenName() ?: return@LaunchedEffect
        if (screen != lastScreen) Telemetry.navigation(lastScreen, screen)
        lastScreen = screen
    }

    // Links, shortcuts and reminders
    LaunchedEffect(pendingNavigation.value) {
        val target = pendingNavigation.value ?: return@LaunchedEffect
        pendingNavigation.value = null
        when (target) {
            is PendingNavigation.RouteList -> {
                val key = target.key
                // The launch link, already opened by the initial back stack (the steps below would end the same)
                if (backStack.size == 2 && backStack.last() == key) return@LaunchedEffect
                if (key.deepLink) {
                    // As RN: what the previous link opened goes, and so do sheets over the planner's stack; the rider's own
                    // screens stay under the new list
                    val previous = backStack.indexOfFirst { it is RouteListKey && it.deepLink }
                    if (previous > 0) while (backStack.size > previous) backStack.removeAt(backStack.lastIndex)
                    while (backStack.size > 1 && backStack.last().isModalKey()) backStack.removeAt(backStack.lastIndex)
                } else {
                    while (backStack.size > 1) backStack.removeAt(backStack.lastIndex)
                }
                backStack.add(key)
            }
            is PendingNavigation.ActiveRide -> backStack.openActiveRide(target.key)
            // A card already open on top is kept rather than stacked again
            is PendingNavigation.Station -> if (backStack.last() != target.key) {
                if (backStack.last() is StationKey && backStack.getOrNull(backStack.size - 2).isStatusMapKey()) {
                    // One card at a time over the status page, which stays
                    backStack[backStack.lastIndex] = target.key
                } else {
                    if (!backStack.last().isStatusMapKey()) backStack.add(ServiceStatusKey)
                    backStack.add(target.key)
                }
            }
        }
    }

    val isWideMap = isMapWindow()
    MapLayout(
        mapLayout,
        mapTop,
        statusMap = mapStatus?.let { key -> { insets -> StatusMapBesideCard(key, stationOnSheet ?: (backStack.lastOrNull() as? StationKey)?.stationId, insets, openLine) } },
    ) {
        CompositionLocalProvider(LocalSnackbarHostState provides snackbar, LocalPinnedHeaderState provides pinned) {
            Box(Modifier.fillMaxSize()) {
                if (!isWideMap) {
                    PhoneStatusMap(
                        sheet = statusSheet,
                        key = mapStatus,
                        stationId = stationOnSheet,
                        interactive = backStack.lastOrNull().isStatusMapKey() || stationOnSheet != null,
                        warm = backStack.lastOrNull() == PlannerKey,
                        onOpenLine = openLine,
                        modifier = Modifier.zIndex(-2f),
                    )
                }
                val entries = rememberDecoratedNavEntries<NavKey>(
                    backStack = if (preload == null) backStack else backStack + preload,
                    entryDecorators = listOf(
                        rememberSaveableStateHolderNavEntryDecorator(),
                        rememberViewModelStoreNavEntryDecorator(),
                    ),
                    entryProvider = entryProvider {
                        entry<PlannerKey> {
                            placement.Planner()
                            PlannerScreen(
                                onSelectStation = { push(SelectStationKey(it)) },
                                onPrepared = { prepared = it },
                                onFindRoutes = { o, d, time, type ->
                                    push(RouteListKey(o, d, time.toString(), type.value))
                                },
                                onOpenSettings = { push(SettingsKey) },
                                onOpenServiceStatus = { push(ServiceStatusKey) },
                                onOpenActiveRide = { push(ActiveRideKey(it)) },
                                onOpenVoucher = { push(VoucherTicketKey(it)) },
                            )
                        }
                        entry<SelectStationKey> { key ->
                            SelectStationScreen(
                                key = key,
                                onClose = { popFrom(key) },
                                onPicked = { o, d -> key.list?.let { backStack.moveRouteList(it, o, d) } },
                                onRouteReplaced = { newRoute ->
                                    backStack.remove(key)
                                    key.replacing?.let { replaced ->
                                        // The active ride screen holds its route inside its key; once the ride ended it's plain route details
                                        val index = backStack.indexOfLast { it == replaced || (it is ActiveRideKey && it.details == replaced) }
                                        if (index >= 0) backStack[index] = newRoute
                                    }
                                },
                            )
                        }
                        entry<RouteListKey>(metadata = listMetadata) { key ->
                            RouteListScreen(
                                key = key,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onSelectStation = { push(SelectStationKey(it, list = key)) },
                                onOpenRoute = { route ->
                                    // Another station's night train opens between its own stations, which its details then show
                                    val alternative = route.alternative
                                    val details = RouteDetailsKey(
                                        alternative?.originId ?: key.originId,
                                        alternative?.destinationId ?: key.destinationId,
                                        route.departureTime.toString(),
                                        route.trainNumbers,
                                        route.viaStationId,
                                        askedOriginId = key.originId.takeIf { alternative != null },
                                        askedDestinationId = key.destinationId.takeIf { alternative != null },
                                    )
                                    push(details)
                                },
                                onStationsChanged = { o, d -> backStack.moveRouteList(key, o, d) },
                                // As on iOS, the line's page pushes alone; Back returns to the list
                                onOpenLine = { push(LineStatusKey(it)) },
                                onOpenStations = { push(RouteStationsKey(key.originId, key.destinationId)) },
                            )
                        }
                        entry<RouteDetailsKey> { key ->
                            RouteDetailsScreen(
                                key = key,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onChangeStation = { push(it) },
                                onReplace = { backStack.replace(key, it) },
                                onOpen = push,
                            )
                        }
                        entry<ActiveRideKey>(metadata = slideUp) { key ->
                            RouteDetailsScreen(
                                key = key.details,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onChangeStation = { push(it) },
                                onReplace = { },
                                onOpen = push,
                                activeRide = true,
                            )
                        }
                        // Settings slides up like the Service Status sheet; its pages push within it
                        entry<SettingsKey>(metadata = slideUp) {
                            SettingsScreen(
                                onBack = { popFrom(SettingsKey) },
                                onLanguage = { push(LanguageKey) },
                                onAppearance = { push(AppearanceKey) },
                                onLive = { push(LiveSettingsKey) },
                                onAbout = { push(AboutKey) },
                            )
                        }
                        // The Service Status screens slide up like the RN modal sheet; a line and a station push within it
                        entry<ServiceStatusKey>(metadata = slideUp + statusOverMap()) {
                            ServiceStatusScreen(
                                onClose = { popFrom(ServiceStatusKey) },
                                onSelectLine = { push(LineStatusKey(it)) },
                                onOpenNotifications = { push(NotificationsKey) },
                                onOpenUpdate = { push(ServiceUpdateKey(it)) },
                            )
                        }
                        entry<ServiceUpdateKey>(metadata = statusOverMap(isUpdate = true)) { key ->
                            ServiceUpdateScreen(key.updateId, onBack = { popFrom(key) }, onSelectLine = { push(LineStatusKey(it)) })
                        }
                        entry<LineStatusKey>(metadata = statusOverMap()) { key ->
                            LineScreen(
                                key.lineId,
                                onBack = { popFrom(key) },
                                onSelectStation = { push(StationKey(it)) },
                                onSelectTrain = { push(LineTrainKey(key.lineId, it)) },
                            )
                        }
                        entry<LineTrainKey>(metadata = statusOverMap()) { key ->
                            LineTrainScreen(
                                key.lineId,
                                key.trainNumber,
                                onBack = { popFrom(key) },
                                onSelectStation = { push(StationKey(it)) },
                            )
                        }
                        entry<StationKey>(metadata = { stationOverMap(it.stationId) }) { key ->
                            StationScreen(
                                key.stationId,
                                onClose = { popFrom(key) },
                                onOpenLine = { push(LineStatusKey(it)) },
                                onOpenTrain = { lineId, trainNumber -> push(LineTrainKey(lineId, trainNumber)) },
                                onOpenUpdate = { push(ServiceUpdateKey(it)) },
                            )
                        }
                        // The other station's card is the same entry, so it takes this one's place without a transition
                        entry<RouteStationsKey>(
                            clazzContentKey = { "route-stations-${it.originId}-${it.destinationId}" },
                            metadata = slideUp + routeStationsOverMap(),
                        ) { key ->
                            RouteStationsScreen(
                                key = key,
                                stations = stations,
                                onSelect = { backStack.replace(key, key.copy(stationId = it)) },
                                onClose = { popFrom(key) },
                                onOpenLine = { push(LineStatusKey(it)) },
                                onOpenTrain = { lineId, trainNumber -> push(LineTrainKey(lineId, trainNumber)) },
                                onOpenUpdate = { push(ServiceUpdateKey(it)) },
                            )
                        }
                        entry<NotificationsKey> {
                            NotificationsScreen(
                                onBack = { popFrom(NotificationsKey) },
                                onOpenStationCard = { push(StationKey(it)) },
                            )
                        }
                        entry<AboutKey> { AboutScreen(onBack = { popFrom(AboutKey) }, onPrivacy = { push(PrivacyKey) }) }
                        entry<PrivacyKey> {
                            PrivacyScreen(
                                onBack = { popFrom(PrivacyKey) },
                                // Everything starts over on the planner, as the RN app's restart did
                                onDataDeleted = { while (backStack.size > 1) backStack.removeAt(backStack.lastIndex) },
                            )
                        }
                        entry<VoucherOrderKey>(metadata = slideUp) { key ->
                            VoucherOrderScreen(
                                train = key.train,
                                stations = stations,
                                onClose = closeVoucherFlow,
                                onCodeSent = { phone -> push(VoucherCodeKey(key.train, phone)) },
                            )
                        }
                        entry<VoucherCodeKey> { key ->
                            VoucherCodeScreen(
                                phone = key.phone,
                                onBack = { popFrom(key) },
                                // The code is spent, so going back from the next step returns to the phone number
                                onVerified = { backStack.replace(key, VoucherPassengersKey(key.train, key.phone)) },
                            )
                        }
                        entry<VoucherPassengersKey> { key ->
                            VoucherPassengersScreen(
                                train = key.train,
                                phone = key.phone,
                                stations = stations,
                                onBack = { popFrom(key) },
                                // The ordering steps go: the ticket is all that's left, so Back (predictive too) simply closes it
                                onOrdered = { code ->
                                    closeVoucherFlow()
                                    backStack.add(VoucherTicketKey(code))
                                },
                                onSignInExpired = { popFrom(key) },
                            )
                        }
                        entry<VoucherTicketKey>(metadata = slideUp) { key ->
                            VoucherTicketScreen(code = key.code, stations = stations, onClose = closeVoucherFlow)
                        }
                        entry<LiveSettingsKey> { LiveSettingsScreen(onBack = { popFrom(LiveSettingsKey) }, onAlarmSound = { push(AlarmSoundKey) }) }
                        entry<AlarmSoundKey> { AlarmSoundScreen(onBack = { popFrom(AlarmSoundKey) }) }
                        entry<LanguageKey> { LanguageScreen(onBack = { popFrom(LanguageKey) }) }
                        entry<AppearanceKey> { AppearanceScreen(onBack = { popFrom(AppearanceKey) }) }
                    },
                )
                val list = entries.plannerList()
                val destination = remember(list?.contentKey) { list?.let { RouteListPlacement.Destination(it) } }
                val visible = remember(entries, preload) {
                    placement.displayEntries(entries, destination, preloading = preload != null)
                }
                // The map layout has a map behind everything already
                val overMap = LocalMapLayout.current == null
                val strategies = remember(overMap, statusSheet) {
                    val pages = StatusOverMapStrategy(
                        sheet = statusSheet,
                        transition = { forward -> sharedAxis(if (forward) SlideDirection.Start else SlideDirection.End) },
                    )
                    listOfNotNull<SceneStrategy<NavKey>>(pages.takeIf { overMap }, SinglePaneSceneStrategy())
                }
                NavDisplay(
                    entries = visible,
                    sceneStrategies = strategies,
                    onBack = goBack,
                    transitionSpec = { sharedAxis(SlideDirection.Start) },
                    popTransitionSpec = { sharedAxis(SlideDirection.End) },
                    predictivePopTransitionSpec = { edge ->
                        sharedAxis(backDirection(edge), predictive = true)
                    },
                )
                placement.Content(destination, active = preload == null && list === entries.last())
                PinnedRouteHeaderOverlay(pinned) { destination == null || placement.pinHeader }
                SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding())
            }
        }
    }
}

/**
 * One owner for the system bar icons: light over the photo headers and in dark mode, dark otherwise. In the map layout
 * the status bar is over the map, which is light or dark with the theme.
 */
@Composable
private fun SystemBarIcons(top: NavKey?, overMap: Boolean, stations: StationsRepository) {
    val view = LocalView.current
    val dark = BetterRailTheme.colors.isDark
    // A station's card puts its photo under the status bar
    val photoHeader = top is StationKey && stations[top.stationId]?.imageUri != null
    val lightStatusIcons = dark || (!overMap && (top is RouteListKey || top is RouteDetailsKey || top is ActiveRideKey || photoHeader))
    LaunchedEffect(view, lightStatusIcons, dark) {
        val window = (view.context as? Activity)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !lightStatusIcons
            isAppearanceLightNavigationBars = !dark
        }
    }
}

