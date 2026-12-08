package com.betterrail.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.res.stringArrayResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import com.betterrail.BetterRailApplication
import com.betterrail.R
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.stations.Station
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.AppLocale
import com.betterrail.ui.components.SettingRow
import com.betterrail.ui.components.SettingsDivider
import com.betterrail.ui.components.SettingsGroup
import com.betterrail.ui.components.StationCard
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.selectstation.SearchField
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.ui.theme.ColorSchemePreference
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.launch

@EntryPoint
@InstallIn(SingletonComponent::class)
internal interface WidgetConfigEntryPoint {
    fun widgets(): WidgetRepository
    fun stations(): StationsRepository
    fun userData(): UserDataRepository
}

/**
 * Picks a widget's route and options (RN BaseWidgetConfigActivity), when the launcher adds or reconfigures a widget,
 * or the widget is tapped before it has a route.
 */
abstract class WidgetConfigActivity : AppCompatActivity() {
    private var appWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(AppLocale.withAppLocale(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(navigationBarStyle = SystemBarStyle.auto(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        // Backing out leaves a newly added widget unplaced, as the launcher expects
        setResult(RESULT_CANCELED)
        appWidgetId = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID) ?: AppWidgetManager.INVALID_APPWIDGET_ID
        // Only a widget of this app (exported="false" as in RN, but a launcher could still pass any id)
        val provider = AppWidgetManager.getInstance(this).getAppWidgetInfo(appWidgetId)?.provider
        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID || provider?.packageName != packageName) {
            finish()
            return
        }
        val deps = EntryPointAccessors.fromApplication(applicationContext, WidgetConfigEntryPoint::class.java)
        val prefill = intent.getStringExtra(EXTRA_PREFILL_ORIGIN_ID) to intent.getStringExtra(EXTRA_PREFILL_DESTINATION_ID)

        setContent {
            var existing by remember { mutableStateOf<Loaded?>(null) }
            LaunchedEffect(Unit) {
                (application as BetterRailApplication).awaitReady()
                existing = Loaded(deps.widgets().configs.get(appWidgetId))
            }
            val settings by deps.userData().settings.collectAsStateWithLifecycle(initialValue = null)
            val loaded = existing ?: return@setContent
            val current = settings ?: return@setContent
            BetterRailTheme(themeId = current.accentTheme, colorSchemePreference = ColorSchemePreference.from(current.colorScheme)) {
                // Bar icons follow the app's scheme, which can differ from the system's
                val dark = com.betterrail.ui.theme.BetterRailTheme.colors.isDark
                androidx.compose.runtime.SideEffect {
                    androidx.core.view.WindowCompat.getInsetsController(window, window.decorView).apply {
                        isAppearanceLightStatusBars = !dark
                        isAppearanceLightNavigationBars = !dark
                    }
                }
                WidgetConfigScreen(
                    stations = deps.stations(),
                    existing = loaded.config,
                    prefill = prefill,
                    onCancel = { finish() },
                    onSave = { config, onFailed -> save(deps.widgets(), config, loaded.config, onFailed) },
                )
            }
        }
    }

    private class Loaded(val config: WidgetConfig?)

    private fun save(widgets: WidgetRepository, config: WidgetConfig, previous: WidgetConfig?, onFailed: () -> Unit) {
        lifecycleScope.launch {
            try {
                widgets.configs.save(appWidgetId, config)
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                android.util.Log.w("Widgets", "Could not save the widget's route", e)
                onFailed()
                return@launch
            }
            val routeChanged = previous == null || previous.originId != config.originId || previous.destinationId != config.destinationId ||
                previous.maxChanges != config.maxChanges || previous.autoReverseRoute != config.autoReverseRoute
            WidgetUpdates.ensureScheduled(applicationContext)
            // The refresh redraws from what's stored first; the result doesn't wait for it
            WidgetUpdates.refreshNow(applicationContext, forceWidgetId = appWidgetId.takeIf { routeChanged }, restart = true)
            setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId))
            // Opened from the app's "Add widget": back to the home screen, where the widget is
            if (intent.hasExtra(EXTRA_PREFILL_ORIGIN_ID)) WidgetPinning.showHomeScreen(this@WidgetConfigActivity)
            finish()
        }
    }

    companion object {
        const val EXTRA_PREFILL_ORIGIN_ID = "com.betterrail.widget.PREFILL_ORIGIN_ID"
        const val EXTRA_PREFILL_DESTINATION_ID = "com.betterrail.widget.PREFILL_DESTINATION_ID"
    }
}

// The RN class names, which launchers hold for placed widgets' reconfigure action
class CompactWidget2x2ConfigActivity : WidgetConfigActivity()
class CompactWidget4x2ConfigActivity : WidgetConfigActivity()
class CompactWidget4x3ConfigActivity : WidgetConfigActivity()

private enum class Picking { Origin, Destination }

/** The change limit options in the RN spinner's order: no limit, direct only, up to one change. */
private val MaxChangesOptions = listOf<Int?>(null, 0, 1)

@Composable
private fun WidgetConfigScreen(
    stations: StationsRepository,
    existing: WidgetConfig?,
    prefill: Pair<String?, String?>,
    onCancel: () -> Unit,
    onSave: (WidgetConfig, onFailed: () -> Unit) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    var originId by rememberSaveable { mutableStateOf(existing?.originId ?: prefill.first?.takeIf { stations[it] != null }) }
    var destinationId by rememberSaveable { mutableStateOf(existing?.destinationId ?: prefill.second?.takeIf { stations[it] != null }) }
    var allowReversal by rememberSaveable { mutableStateOf(existing?.allowRouteReversal ?: true) }
    var autoReverse by rememberSaveable { mutableStateOf(existing?.autoReverseRoute ?: false) }
    var maxChanges by rememberSaveable { mutableStateOf(existing?.maxChanges?.takeIf { it in MaxChangesOptions }) }
    // RN opened the advanced options when any of them was set
    var advanced by rememberSaveable { mutableStateOf(existing != null && (existing.allowRouteReversal || existing.autoReverseRoute || existing.maxChanges != null)) }
    // Saved as its ordinal: a primitive survives process death whatever R8 does to the enum
    var pickingOrdinal by rememberSaveable { mutableStateOf<Int?>(null) }
    val picking = pickingOrdinal?.let { Picking.entries.getOrNull(it) }
    var saving by remember { mutableStateOf(false) }
    val valid = originId != null && destinationId != null && originId != destinationId

    picking?.let { which ->
        BackHandler { pickingOrdinal = null }
        StationPicker(stations, onPick = { station ->
            if (which == Picking.Origin) originId = station.id else destinationId = station.id
            pickingOrdinal = null
        }, onClose = { pickingOrdinal = null })
        return
    }

    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.widget_configure_title), style = BetterRailTheme.skin.heading(19f, FontWeight.Normal)) },
                navigationIcon = {
                    IconButton(onClick = onCancel) { Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.widget_cancel), tint = colors.accentText) }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.background, titleContentColor = colors.accentText),
                scrollBehavior = scrollBehavior,
            )
        },
        bottomBar = {
            Row(
                Modifier.fillMaxWidth().background(colors.background).navigationBarsPadding().padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.End),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onCancel) { Text(stringResource(R.string.widget_cancel), color = colors.label) }
                Button(
                    onClick = {
                        if (!valid || saving) return@Button
                        saving = true
                        onSave(
                            WidgetConfig(
                                originId = originId!!,
                                destinationId = destinationId!!,
                                // Names are looked up in the app language when drawing
                                allowRouteReversal = allowReversal,
                                autoReverseRoute = autoReverse,
                                manualOverrideUntil = 0,
                                maxChanges = maxChanges,
                            ),
                            { saving = false },
                        )
                    },
                    enabled = valid && !saving,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.primary, contentColor = colors.whiteText),
                ) {
                    Text(stringResource(if (existing != null) R.string.widget_edit else R.string.widget_add))
                }
            }
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(16.dp)) {
            Text(
                stringResource(R.string.widget_configure_description),
                style = BetterRailTheme.skin.label(15f),
                color = colors.label,
                modifier = Modifier.padding(bottom = 16.dp),
            )
            SettingsGroup {
                StationRow(stringResource(R.string.widget_from_label), stations[originId]?.name(language)) { pickingOrdinal = Picking.Origin.ordinal }
                SettingsDivider()
                StationRow(stringResource(R.string.widget_to_label), stations[destinationId]?.name(language)) { pickingOrdinal = Picking.Destination.ordinal }
            }
            SettingsGroup {
                SettingRow(stringResource(R.string.widget_advanced_label), accessory = {
                    Icon(Icons.Filled.KeyboardArrowDown, contentDescription = null, tint = colors.dim, modifier = Modifier.rotate(if (advanced) 180f else 0f))
                }, onClick = { advanced = !advanced })
                AnimatedVisibility(advanced) {
                    Column {
                        SettingsDivider()
                        SettingRow(stringResource(R.string.widget_allow_route_reversal), toggle = allowReversal, onToggle = { allowReversal = it })
                        SettingsDivider()
                        SettingRow(stringResource(R.string.widget_auto_reverse_route), toggle = autoReverse, onToggle = { autoReverse = it })
                        Text(
                            stringResource(R.string.widget_auto_reverse_description),
                            style = BetterRailTheme.skin.label(13f),
                            color = colors.label,
                            modifier = Modifier.padding(start = 20.dp, end = 20.dp, bottom = 12.dp),
                        )
                        SettingsDivider()
                        Text(
                            stringResource(R.string.widget_max_changes_label),
                            style = BetterRailTheme.skin.label(16.5f),
                            color = colors.text,
                            modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 12.dp),
                        )
                        val labels = stringArrayResource(R.array.widget_max_changes_options)
                        Column(Modifier.selectableGroup().padding(bottom = 8.dp)) {
                            MaxChangesOptions.forEachIndexed { index, option ->
                                Row(
                                    Modifier.fillMaxWidth()
                                        .selectable(selected = maxChanges == option, role = Role.RadioButton, onClick = { maxChanges = option })
                                        .padding(horizontal = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    RadioButton(selected = maxChanges == option, onClick = null, colors = RadioButtonDefaults.colors(selectedColor = colors.primary))
                                    Text(labels.getOrElse(index) { "" }, style = BetterRailTheme.skin.label(15f), color = colors.text, modifier = Modifier.padding(vertical = 12.dp))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StationRow(title: String, station: String?, onClick: () -> Unit) {
    val colors = BetterRailTheme.colors
    Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 20.dp, vertical = 12.dp)) {
        Text(title, style = BetterRailTheme.skin.label(13f), color = colors.label)
        Text(
            station ?: stringResource(R.string.widget_select_station),
            style = BetterRailTheme.skin.label(17f, if (station != null) FontWeight.Medium else FontWeight.Normal),
            color = if (station != null) colors.text else colors.dim,
            modifier = Modifier.padding(top = 2.dp),
        )
    }
}

/** The app's station search: the same matching and station tiles as the planner's picker. */
@Composable
private fun StationPicker(stations: StationsRepository, onPick: (Station) -> Unit, onClose: () -> Unit) {
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    var query by rememberSaveable { mutableStateOf("") }
    val results = remember(query, language) {
        if (query.isBlank()) stations.stations.sortedBy { it.name(language) } else stations.search(query)
    }
    Column(Modifier.fillMaxSize().background(colors.secondaryBackground)) {
        Row(
            Modifier.fillMaxWidth().background(colors.background).statusBarsPadding().padding(start = 12.dp, end = 12.dp, bottom = 12.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SearchField(query, { query = it }, autoFocus = true, modifier = Modifier.weight(1f))
            TextButton(onClick = onClose) {
                Text(stringResource(R.string.common_cancel), style = BetterRailTheme.skin.button(16f, FontWeight.Normal), color = colors.link)
            }
        }
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = PaddingValues(top = 12.dp)) {
            items(results, key = { it.id }) { station ->
                StationCard(
                    name = station.name(language),
                    imageUri = station.imageUri,
                    onClick = { onPick(station) },
                    modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 12.dp),
                )
            }
            item { Spacer(Modifier.navigationBarsPadding().height(8.dp)) }
        }
    }
}
