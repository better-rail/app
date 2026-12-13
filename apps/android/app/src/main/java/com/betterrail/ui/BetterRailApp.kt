package com.betterrail.ui

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.PathEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.Path
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.unveilIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import android.app.Activity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.betterrail.ui.theme.BetterRailTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.MutableState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.unit.IntOffset
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.NavBackStack
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.ui.NavDisplay
import androidx.navigationevent.NavigationEvent
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.components.LocalSharedTransitionScope
import com.betterrail.ui.components.LocalSnackbarHostState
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
import com.betterrail.ui.navigation.ActiveRideKey
import com.betterrail.ui.navigation.AlarmSoundKey
import com.betterrail.ui.navigation.LiveSettingsKey
import com.betterrail.ui.navigation.DelayGuardKey
import com.betterrail.ui.navigation.LineStatusKey
import com.betterrail.ui.navigation.NotificationsKey
import com.betterrail.ui.navigation.NotificationsStationKey
import com.betterrail.ui.navigation.NotificationsStationsKey
import com.betterrail.ui.navigation.ServiceStatusKey
import com.betterrail.ui.navigation.StationKey
import com.betterrail.ui.status.DelayGuardScreen
import com.betterrail.ui.status.LineScreen
import com.betterrail.ui.status.NotificationsScreen
import com.betterrail.ui.status.NotificationsStationScreen
import com.betterrail.ui.status.NotificationsStationsScreen
import com.betterrail.ui.status.ServiceStatusScreen
import com.betterrail.ui.status.StationScreen
import com.betterrail.ui.navigation.PendingNavigation
import com.betterrail.ui.navigation.RouteListDetailSceneStrategy
import com.betterrail.ui.navigation.isTwoPaneWindow
import com.betterrail.ui.navigation.moveRouteList
import com.betterrail.ui.navigation.openActiveRide
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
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
    is StationKey -> "station"
    is NotificationsKey -> "settings/notifications"
    is NotificationsStationsKey -> "settings/notifications-stations"
    is NotificationsStationKey -> "settings/notifications-station"
    is DelayGuardKey -> "settings/notifications-train"
    else -> "other"
}

/** Screens RN presents as modals over the main stack (settings, the active ride, the voucher sheet). */
// The station picker too: a link arriving mid-pick replaces it, as RN dismissed its modal picker
private fun NavKey.isModalKey() = isVoucherKey() || this is SelectStationKey || this is ActiveRideKey || this is SettingsKey || this is LanguageKey ||
    this is AppearanceKey || this is LiveSettingsKey || this is AlarmSoundKey || this is AboutKey || this is PrivacyKey || isStatusKey()

/** The Service Status screens and the notifications settings, a modal stack of their own in RN. */
private fun NavKey.isStatusKey() = this is ServiceStatusKey || this is LineStatusKey || this is StationKey || this is NotificationsKey ||
    this is NotificationsStationsKey || this is NotificationsStationKey || this is DelayGuardKey

private fun NavKey.isVoucherKey() = this is VoucherOrderKey || this is VoucherCodeKey || this is VoucherPassengersKey || this is VoucherTicketKey

private const val PUSH_MS = 450
private const val PUSH_FADE_MS = 83

// Android's fast_out_extra_slow_in, the curve the RN push used
private val EmphasizedEasing = PathEasing(
    Path().apply {
        moveTo(0f, 0f)
        cubicTo(0.05f, 0f, 0.133333f, 0.06f, 0.166666f, 0.4f)
        cubicTo(0.208333f, 0.82f, 0.25f, 1f, 1f, 1f)
    },
)

// The voucher sheet slides up like the RN modal
private val slideUp = NavDisplay.transitionSpec {
    slideInVertically(spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it } togetherWith
        ExitTransition.KeepUntilTransitionsFinished
} + NavDisplay.popTransitionSpec {
    EnterTransition.None togetherWith slideOutVertically(spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it }
}

// The RN route list's Android `fade`: react-native-screens crossfades both screens for 150 ms, on push and pop
private val routeListFade = run {
    val crossfade = { fadeIn(tween(150)) togetherWith fadeOut(tween(150)) }
    NavDisplay.transitionSpec { crossfade() } + NavDisplay.popTransitionSpec { crossfade() }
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
    val snackbar = remember { SnackbarHostState() }
    // Guarded so a double tap can't push the same screen twice or pop two screens
    val push: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() != key) backStack.add(key) }
    val popFrom: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() == key && backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    val goBack: () -> Unit = { if (backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    SystemBarIcons(backStack.lastOrNull(), stations)
    val twoPane = isTwoPaneWindow()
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
                if (backStack.last() !is ServiceStatusKey && backStack.last() !is LineStatusKey) backStack.add(ServiceStatusKey)
                backStack.add(target.key)
            }
        }
    }

    SharedTransitionLayout {
        CompositionLocalProvider(LocalSharedTransitionScope provides this, LocalSnackbarHostState provides snackbar) {
            Box(Modifier.fillMaxSize()) {
                NavDisplay(
                    backStack = backStack,
                    onBack = goBack,
                    entryDecorators = listOf(
                        rememberSaveableStateHolderNavEntryDecorator(),
                        rememberViewModelStoreNavEntryDecorator(),
                    ),
                    sharedTransitionScope = this@SharedTransitionLayout,
                    // Route list and details side by side on a tablet or an unfolded foldable
                    sceneStrategies = remember(twoPane) { listOf(RouteListDetailSceneStrategy(twoPane)) },
                    // The RN app's Android push (react-native-screens default on Android 13+): a quick fade with a 10% drift.
                    // The drift follows the layout direction, so Hebrew drifts in from the left.
                    transitionSpec = {
                        fadeIn(tween(PUSH_FADE_MS, delayMillis = 50, easing = LinearEasing)) +
                            slideIntoContainer(SlideDirection.Start, tween(PUSH_MS, easing = EmphasizedEasing)) { it / 10 } togetherWith
                            slideOutOfContainer(SlideDirection.Start, tween(PUSH_MS, easing = EmphasizedEasing)) { it / 10 }
                    },
                    popTransitionSpec = {
                        slideIntoContainer(SlideDirection.End, tween(PUSH_MS, easing = EmphasizedEasing)) { it / 10 } togetherWith
                            fadeOut(tween(PUSH_FADE_MS, delayMillis = 35, easing = LinearEasing)) +
                            slideOutOfContainer(SlideDirection.End, tween(PUSH_MS, easing = EmphasizedEasing)) { it / 10 }
                    },
                    predictivePopTransitionSpec = { edge ->
                        unveilIn() togetherWith scaleOut(
                            targetScale = 0.85f,
                            transformOrigin = when (edge) {
                                NavigationEvent.EDGE_LEFT -> TransformOrigin(0.8f, 0.5f)
                                NavigationEvent.EDGE_RIGHT -> TransformOrigin(0.2f, 0.5f)
                                else -> TransformOrigin.Center
                            },
                        )
                    },
                    entryProvider = entryProvider {
                        entry<PlannerKey> {
                            PlannerScreen(
                                onSelectStation = { push(SelectStationKey(it)) },
                                onFindRoutes = { o, d, time, type -> push(RouteListKey(o, d, time.toString(), type.value)) },
                                onOpenSettings = { push(SettingsKey) },
                                onOpenServiceStatus = { push(ServiceStatusKey) },
                                // RN pushes the line's screen alone; Back returns to the planner
                                onOpenLineStatus = { push(LineStatusKey(it)) },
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
                        entry<RouteListKey>(metadata = RouteListDetailSceneStrategy.list() + routeListFade) { key ->
                            // Beside the list (two panes), the details opened from it
                            val detailsBeside = { backStack.size >= 2 && backStack.last() is RouteDetailsKey && backStack[backStack.lastIndex - 1] == key }
                            RouteListScreen(
                                key = key,
                                stations = stations,
                                // As system Back: the details beside the list close first
                                onBack = { if (detailsBeside()) backStack.removeAt(backStack.lastIndex) else popFrom(key) },
                                onSelectStation = { push(SelectStationKey(it, list = key)) },
                                onOpenRoute = { route ->
                                    val details = RouteDetailsKey(key.originId, key.destinationId, route.departureTime.toString(), route.trainNumbers, route.viaStationId)
                                    // Beside the list, another route replaces the one shown instead of stacking on it
                                    if (twoPane && detailsBeside()) backStack[backStack.lastIndex] = details else push(details)
                                },
                                onStationsChanged = { o, d -> backStack.moveRouteList(key, o, d) },
                            )
                        }
                        entry<RouteDetailsKey>(metadata = RouteListDetailSceneStrategy.detail()) { key ->
                            RouteDetailsScreen(
                                key = key,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onChangeStation = { push(it) },
                                onReplace = { backStack.replace(key, it) },
                                onOpen = push,
                            )
                        }
                        // Slides up like the RN modal, as a full-screen dialog destination does
                        entry<ActiveRideKey>(
                            metadata = NavDisplay.transitionSpec {
                                slideInVertically(spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it } togetherWith
                                    ExitTransition.KeepUntilTransitionsFinished
                            } + NavDisplay.popTransitionSpec {
                                EnterTransition.None togetherWith slideOutVertically(spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it }
                            },
                        ) { key ->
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
                        entry<SettingsKey> {
                            SettingsScreen(
                                onBack = { popFrom(SettingsKey) },
                                onLanguage = { push(LanguageKey) },
                                onAppearance = { push(AppearanceKey) },
                                onLive = { push(LiveSettingsKey) },
                                onAbout = { push(AboutKey) },
                                onServiceStatus = { push(ServiceStatusKey) },
                                onNotifications = { push(NotificationsKey) },
                            )
                        }
                        // The Service Status screens slide up like the RN modal sheet; a line and a station push within it
                        entry<ServiceStatusKey>(metadata = slideUp) {
                            ServiceStatusScreen(onClose = { popFrom(ServiceStatusKey) }, onSelectLine = { push(LineStatusKey(it)) })
                        }
                        entry<LineStatusKey> { key ->
                            LineScreen(key.lineId, onBack = { popFrom(key) }, onSelectStation = { push(StationKey(it)) })
                        }
                        entry<StationKey> { key -> StationScreen(key.stationId, onClose = { popFrom(key) }) }
                        entry<NotificationsKey> {
                            NotificationsScreen(
                                onBack = { popFrom(NotificationsKey) },
                                onOpenStation = { push(NotificationsStationKey(it)) },
                                onSelectStations = { push(NotificationsStationsKey) },
                                onOpenGuard = { push(DelayGuardKey(it)) },
                            )
                        }
                        entry<NotificationsStationsKey> { NotificationsStationsScreen(onBack = { popFrom(NotificationsStationsKey) }) }
                        entry<NotificationsStationKey> { key ->
                            NotificationsStationScreen(key.stationId, onBack = { popFrom(key) }, onOpenCard = { push(StationKey(it)) })
                        }
                        entry<DelayGuardKey> { key -> DelayGuardScreen(key.draft, onBack = { popFrom(key) }) }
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
                SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding())
            }
        }
    }
}

/** One owner for the system bar icons: light over the photo headers and in dark mode, dark otherwise. */
@Composable
private fun SystemBarIcons(top: NavKey?, stations: StationsRepository) {
    val view = LocalView.current
    val dark = BetterRailTheme.colors.isDark
    // A station's card puts its photo under the status bar
    val photoHeader = top is StationKey && stations[top.stationId]?.imageUri != null
    val lightStatusIcons = dark || top is RouteListKey || top is RouteDetailsKey || top is ActiveRideKey || photoHeader
    LaunchedEffect(view, lightStatusIcons, dark) {
        val window = (view.context as? Activity)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !lightStatusIcons
            isAppearanceLightNavigationBars = !dark
        }
    }
}

