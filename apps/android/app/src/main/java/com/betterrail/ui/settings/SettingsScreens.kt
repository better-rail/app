package com.betterrail.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.ToggleButtonDefaults
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import coil3.compose.AsyncImage
import com.betterrail.BuildConfig
import com.betterrail.R
import com.betterrail.data.buses.TransitApp
import com.betterrail.data.prefs.AppSettings
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.AppLocale
import com.betterrail.ui.buses.title
import com.betterrail.ui.components.NavigateUpLabel
import com.betterrail.ui.components.RouteCard
import com.betterrail.ui.components.SettingRow
import com.betterrail.ui.components.SettingsDivider
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.SettingsGroupTitle
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.AnalyticsProperties
import androidx.compose.runtime.LaunchedEffect
import com.betterrail.ui.ExternalActions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.theme.AccentThemes
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference
import com.betterrail.ui.theme.DarkBaseColors
import com.betterrail.ui.theme.LightBaseColors
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first
import androidx.compose.runtime.rememberCoroutineScope
import com.betterrail.widget.WidgetPinning
import javax.inject.Inject

@HiltViewModel
class SettingsViewModel @Inject constructor(
    private val userData: UserDataRepository,
    private val stations: com.betterrail.data.stations.StationsRepository,
) : ViewModel() {
    val settings: StateFlow<AppSettings> = userData.settings.stateIn(viewModelScope, SharingStarted.Eagerly, AppSettings())

    fun update(transform: (AppSettings) -> AppSettings) = viewModelScope.launch { userData.updateSettings(transform) }

    /** The planned route, if complete; it's what a pinned widget gets */
    suspend fun plannedRoute(): Pair<String, String>? {
        val plan = userData.routePlan.first()
        val origin = plan.origin?.id?.takeIf { stations[it] != null } ?: return null
        val destination = plan.destination?.id?.takeIf { stations[it] != null && it != origin } ?: return null
        return origin to destination
    }

    /** The widget previews' route: the planned one, else the first favorite, else Tel Aviv to Jerusalem (RN useWidgetPreviewRoute). */
    suspend fun previewRoute(): Pair<String, String> = plannedRoute()
        ?: userData.favorites.first().routes.firstOrNull { stations[it.originId] != null && stations[it.destinationId] != null }?.let { it.originId to it.destinationId }
        ?: (com.betterrail.widget.BetterRailWidget.PREVIEW_ORIGIN to com.betterrail.widget.BetterRailWidget.PREVIEW_DESTINATION)
}

/** Settings screens share one scaffold: a title bar with back or close, on the page color. */
@Composable
internal fun SettingsScaffold(title: String, onBack: () -> Unit, close: Boolean = false, content: @Composable () -> Unit) {
    val colors = BetterRailTheme.colors
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = { Text(title, style = BetterRailTheme.skin.heading(19f, FontWeight.Normal)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            if (close) Icons.Filled.Close else Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = stringResource(if (close) R.string.common_close else NavigateUpLabel),
                            tint = colors.accentText,
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.background, titleContentColor = colors.accentText),
                scrollBehavior = scrollBehavior,
            )
        },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            ThemeBackground(fade = ThemeBackgroundFade.Uniform)
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp).navigationBarsPadding()) { content() }
        }
    }
}

@Composable
fun SettingsScreen(
    onBack: () -> Unit,
    onLanguage: () -> Unit,
    onAppearance: () -> Unit,
    onLive: () -> Unit,
    onAbout: () -> Unit,
    viewModel: SettingsViewModel = hiltViewModel(),
) {
    val colors = BetterRailTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    var supportLinkFailed by remember { mutableStateOf(false) }
    var widgetPreview by remember { mutableStateOf<Pair<String, String>?>(null) }
    var pinUnsupported by remember { mutableStateOf(false) }
    SettingsScaffold(stringResource(R.string.settings_title), onBack, close = true) {
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_language), icon = "💬", chevron = true, onClick = onLanguage)
            SettingRow(stringResource(R.string.settings_uiSettings), icon = "🎨", chevron = true, onClick = onAppearance)
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_live), icon = "🚆", chevron = true, onClick = onLive)
            TransitAppRow(TransitApp.fromId(settings.transitApp)) { app ->
                Analytics.track("bus_app_setting_changed", mapOf("app" to (app?.id ?: "ask")))
                viewModel.update { it.copy(transitApp = app?.id) }
            }
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_supportBetterRail), icon = "💖", externalLink = true, onClick = {
                Analytics.track("support_better_rail_press", mapOf("source" to "settings"))
                if (!ExternalActions.openExternal(context, ExternalActions.SUPPORT_BETTER_RAIL_URL)) supportLinkFailed = true
            })
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_addWidget), icon = "📱", onClick = { scope.launch { widgetPreview = viewModel.previewRoute() } })
        }
        SettingsGroup {
            SettingRow(stringResource(R.string.settings_share), icon = "🕺", onClick = { ExternalActions.shareApp(context) })
            SettingRow(stringResource(R.string.settings_rateAndroid), icon = "⭐️", onClick = { ExternalActions.openStoreReviewPage(context) })
            SettingRow(stringResource(R.string.settings_about), icon = "ℹ️", chevron = true, onClick = onAbout)
        }
        Text(
            "Better Rail v${BuildConfig.VERSION_NAME} (Build ${BuildConfig.VERSION_CODE})",
            style = BetterRailTheme.skin.label(16f),
            color = colors.dim,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )
        SocialLinks()
    }
    widgetPreview?.let { (origin, destination) ->
        WidgetPickerDialog(origin, destination, onClose = { widgetPreview = null }, onPin = { family ->
            widgetPreview = null
            scope.launch {
                val route = viewModel.plannedRoute()
                val pinned = WidgetPinning.requestPin(context, family, route?.first, route?.second)
                Analytics.track("widget_pin_requested", mapOf("source" to "settings", "supported" to pinned, "family" to family.key))
                if (!pinned) pinUnsupported = true
            }
        })
    }
    if (pinUnsupported) {
        AlertDialog(
            onDismissRequest = { pinUnsupported = false },
            title = { Text(stringResource(R.string.settings_addWidgetManualTitle)) },
            text = { Text(stringResource(R.string.settings_addWidgetManualMessage)) },
            confirmButton = { TextButton(onClick = { pinUnsupported = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
    if (supportLinkFailed) {
        AlertDialog(
            onDismissRequest = { supportLinkFailed = false },
            title = { Text(stringResource(R.string.common_error)) },
            text = { Text(stringResource(R.string.settings_supportLinkError)) },
            confirmButton = { TextButton(onClick = { supportLinkFailed = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

/**
 * The app a bus line or stop opens in from the buses sheet (`ui/buses/BusesSheet.kt`): the one the rider picked there
 * the first time, changed here, or back to being asked every time.
 */
@Composable
private fun TransitAppRow(current: TransitApp?, onChange: (TransitApp?) -> Unit) {
    val colors = BetterRailTheme.colors
    var expanded by remember { mutableStateOf(false) }
    val value = stringResource(current?.title ?: R.string.buses_settingsAsk)
    Box {
        SettingRow(
            stringResource(R.string.buses_settingsApp),
            icon = "🚌",
            accessory = { Text(value, style = BetterRailTheme.skin.label(15f), color = colors.label, maxLines = 1) },
            onClick = { expanded = true },
        )
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            (listOf<TransitApp?>(null) + TransitApp.entries).forEach { app ->
                DropdownMenuItem(
                    text = { Text(stringResource(app?.title ?: R.string.buses_settingsAsk)) },
                    trailingIcon = if (app == current) ({ Text("✓", color = colors.accentText) }) else null,
                    onClick = {
                        expanded = false
                        onChange(app)
                    },
                )
            }
        }
    }
}

/** Per-app language: AppCompat recreates the screen in place, so unlike the RN app there's no restart to confirm. */
@Composable
fun LanguageScreen(onBack: () -> Unit) {
    val current = currentLanguage()
    val context = LocalContext.current
    val options = listOf(AppLanguage.Hebrew to "עברית", AppLanguage.Arabic to "العربية", AppLanguage.English to "English", AppLanguage.Russian to "Русский")
    SettingsScaffold(stringResource(R.string.settings_language), onBack) {
        SettingsGroup {
            options.forEach { (language, label) ->
                SettingRow(label, selected = language == current, onClick = { if (language != current) AppLocale.set(context, language) })
            }
        }
    }
}

@Composable
fun AppearanceScreen(onBack: () -> Unit, viewModel: SettingsViewModel = hiltViewModel()) {
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val colors = BetterRailTheme.colors
    SettingsScaffold(stringResource(R.string.settings_uiSettings), onBack) {
        SettingsGroupTitle(stringResource(R.string.settings_routeCard))
        SettingsGroup {
            Box(Modifier.padding(12.dp)) {
                RouteCard(
                    route = previewRoute(),
                    showHeader = settings.showRouteCardHeader,
                    hideSlowTrains = false,
                    isPast = false,
                    onClick = null,
                    previewBackground = colors.background,
                )
            }
            SettingRow(
                stringResource(R.string.settings_showRouteCardHeader),
                toggle = settings.showRouteCardHeader,
                onToggle = { value ->
                    Analytics.track(if (value) "route_card_header_enabled" else "route_card_header_disabled", mapOf("source" to "settings"))
                    Analytics.setUserProperty("route_card_header_enabled", value.toString())
                    viewModel.update { it.copy(showRouteCardHeader = value) }
                },
            )
        }

        SettingsGroupTitle(stringResource(R.string.settings_accentTheme))
        SettingsGroup {
            ThemePicker(AccentThemes.resolve(settings.accentTheme)) { id ->
                Analytics.track("accent_theme_changed", mapOf("source" to "settings", "previous_theme" to settings.accentTheme, "accent_theme" to id))
                Analytics.setUserProperty("accent_theme", id)
                viewModel.update { it.copy(accentTheme = id) }
            }
            SettingRow(
                stringResource(R.string.settings_themeBackground),
                toggle = settings.showThemeBackground,
                onToggle = { value ->
                    Analytics.track(if (value) "theme_background_enabled" else "theme_background_disabled", mapOf("source" to "settings", "accent_theme" to settings.accentTheme))
                    Analytics.setUserProperty("theme_background_enabled", value.toString())
                    viewModel.update { it.copy(showThemeBackground = value) }
                },
            )
            SettingsDivider()
            ColorSchemePicker(ColorSchemePreference.from(settings.colorScheme)) { pref ->
                Analytics.track(
                    "color_scheme_changed",
                    mapOf(
                        "source" to "settings",
                        "previous_preference" to settings.colorScheme,
                        "color_scheme_preference" to pref.value,
                        "color_scheme" to AnalyticsProperties.systemScheme(context),
                    ),
                )
                viewModel.update { it.copy(colorScheme = pref.value) }
            }
        }
    }
}

private val themes = listOf(
    Triple("default", R.string.settings_accentThemeDefault, R.drawable.theme_swatch_classic),
    Triple("telAviv", R.string.settings_accentThemeTelAviv, R.drawable.theme_swatch_tel_aviv),
    Triple("jerusalem", R.string.settings_accentThemeJerusalem, R.drawable.theme_swatch_jerusalem),
    Triple("haifa", R.string.settings_accentThemeHaifa, R.drawable.theme_swatch_haifa),
)

/** The four themes as illustrated swatches, ringed in the theme's own primary when picked (accent-theme-picker.tsx). */
@Composable
private fun ThemePicker(selected: String, onSelect: (String) -> Unit) {
    val colors = BetterRailTheme.colors
    Row(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 8.dp, start = 8.dp, end = 8.dp)) {
        themes.forEach { (id, label, swatch) ->
            val isSelected = id == selected
            val def = AccentThemes.definition(id)
            val ring = def?.let { (if (colors.isDark) it.dark else it.light).colors.primary }
                ?: (if (colors.isDark) DarkBaseColors else LightBaseColors).primary
            Column(
                Modifier.weight(1f).selectable(isSelected, role = Role.RadioButton, onClick = { onSelect(id) }),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.border(2.5.dp, if (isSelected) ring else Color.Transparent, CircleShape).padding(5.dp)) {
                    AsyncImage(swatch, null, Modifier.size(44.dp).clip(CircleShape).border(0.5.dp, colors.separator, CircleShape), contentScale = ContentScale.Crop)
                }
                Text(
                    stringResource(label),
                    style = BetterRailTheme.skin.label(13f, if (isSelected) FontWeight.SemiBold else FontWeight.Normal),
                    color = if (isSelected) colors.text else colors.label,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 8.dp),
                )
            }
        }
    }
}

@Composable
private fun ColorSchemePicker(value: ColorSchemePreference, onChange: (ColorSchemePreference) -> Unit) {
    val colors = BetterRailTheme.colors
    val labels = mapOf(
        ColorSchemePreference.Automatic to R.string.settings_colorSchemeAutomatic,
        ColorSchemePreference.Light to R.string.settings_colorSchemeLight,
        ColorSchemePreference.Dark to R.string.settings_colorSchemeDark,
    )
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp)) {
        Text(stringResource(R.string.settings_colorScheme), style = BetterRailTheme.skin.label(16.5f), color = colors.text)
        Row(
            Modifier.fillMaxWidth().padding(top = 8.dp).selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
        ) {
            val options = ColorSchemePreference.entries
            options.forEachIndexed { index, pref ->
                ToggleButton(
                    checked = pref == value,
                    onCheckedChange = { if (pref != value) onChange(pref) },
                    shapes = when (index) {
                        0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                        options.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                        else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                    },
                    colors = ToggleButtonDefaults.colors(
                        checkedContainerColor = colors.primary,
                        checkedContentColor = colors.whiteText,
                        containerColor = colors.inputPlaceholderBackground,
                        contentColor = colors.text,
                    ),
                    modifier = Modifier.weight(1f).semantics { role = Role.RadioButton },
                ) {
                    Text(stringResource(labels.getValue(pref)), maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** A sample route for the appearance preview, like RouteCardPreview. */
internal fun previewRoute(): RouteItem {
    val departure = IsraelTime.now().toLocalDate().atTime(10, 0)
    val arrival = departure.plusMinutes(35)
    val train = Train(
        trainNumber = 130, originStationId = 3700, destinationStationId = 2300, departureTime = departure, arrivalTime = arrival,
        originPlatform = 3, destinationPlatform = 2, stopStations = emptyList(), routeStations = emptyList(), lastStopStationId = 2300,
        isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )
    return RouteItem(departure, arrival, listOf(train), delay = 0, isCancelled = false)
}

