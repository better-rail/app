package com.betterrail.ui

import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.spring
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
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically

private fun NavBackStack<NavKey>.replace(old: NavKey, new: NavKey) {
    val index = lastIndexOf(old)
    if (index >= 0) set(index, new)
}

@Composable
fun BetterRailApp(stations: StationsRepository, openRouteList: MutableState<RouteListKey?>) {
    val backStack = rememberNavBackStack(PlannerKey)
    val snackbar = remember { SnackbarHostState() }
    // Guarded so a double tap can't push the same screen twice or pop two screens
    val push: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() != key) backStack.add(key) }
    val popFrom: (NavKey) -> Unit = { key -> if (backStack.lastOrNull() == key && backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    val goBack: () -> Unit = { if (backStack.size > 1) backStack.removeAt(backStack.lastIndex) }
    SystemBarIcons(backStack.lastOrNull())

    // A tapped recurring ride reminder opens its route list over the planner
    LaunchedEffect(openRouteList.value) {
        val key = openRouteList.value ?: return@LaunchedEffect
        openRouteList.value = null
        while (backStack.size > 1) backStack.removeAt(backStack.lastIndex)
        backStack.add(key)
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
                    // Slides follow the layout direction, so Hebrew pushes from the left
                    transitionSpec = {
                        slideIntoContainer(SlideDirection.Start, spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) togetherWith
                            slideOutOfContainer(SlideDirection.Start, spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it / 4 } + fadeOut()
                    },
                    popTransitionSpec = {
                        slideIntoContainer(SlideDirection.End, spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold)) { it / 4 } + fadeIn() togetherWith
                            slideOutOfContainer(SlideDirection.End, spring(dampingRatio = 0.9f, stiffness = 380f, visibilityThreshold = IntOffset.VisibilityThreshold))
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
                                onOpenActiveRide = { push(ActiveRideKey(it)) },
                            )
                        }
                        entry<SelectStationKey> { key ->
                            SelectStationScreen(
                                key = key,
                                onClose = { popFrom(key) },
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
                        entry<RouteListKey> { key ->
                            RouteListScreen(
                                key = key,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onSelectStation = { push(SelectStationKey(it)) },
                                onOpenRoute = { route ->
                                    push(
                                        RouteDetailsKey(key.originId, key.destinationId, route.departureTime.toString(), route.trainNumbers, route.viaStationId),
                                    )
                                },
                                onStationsChanged = { o, d -> backStack.replace(key, key.copy(originId = o, destinationId = d)) },
                            )
                        }
                        entry<RouteDetailsKey> { key ->
                            RouteDetailsScreen(
                                key = key,
                                stations = stations,
                                onBack = { popFrom(key) },
                                onChangeStation = { push(it) },
                                onReplace = { backStack.replace(key, it) },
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
                                activeRide = true,
                            )
                        }
                        entry<SettingsKey> {
                            SettingsScreen(
                                onBack = { popFrom(SettingsKey) },
                                onLanguage = { push(LanguageKey) },
                                onAppearance = { push(AppearanceKey) },
                                onLive = { push(LiveSettingsKey) },
                            )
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
private fun SystemBarIcons(top: NavKey?) {
    val view = LocalView.current
    val dark = BetterRailTheme.colors.isDark
    val lightStatusIcons = dark || top is RouteListKey || top is RouteDetailsKey || top is ActiveRideKey
    LaunchedEffect(view, lightStatusIcons, dark) {
        val window = (view.context as? Activity)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = !lightStatusIcons
            isAppearanceLightNavigationBars = !dark
        }
    }
}

