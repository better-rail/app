package com.betterrail.ui.selectstation

import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Star
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material3.ripple
import com.betterrail.PerfTrace
import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.graphics.Insets
import android.os.Build
import android.view.View
import android.view.WindowInsetsAnimationControlListener
import android.view.WindowInsetsAnimationController
import android.view.animation.LinearInterpolator
import android.view.animation.PathInterpolator
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.border
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import com.betterrail.ui.rememberHaptics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.stations.AppLanguage
import com.betterrail.ui.components.LocalSnackbarHostState
import com.betterrail.ui.components.PressPosition
import com.betterrail.ui.components.StationCard
import com.betterrail.ui.components.ThemeBackground
import com.betterrail.ui.components.ThemeBackgroundFade
import com.betterrail.ui.components.TintedIcon
import com.betterrail.ui.components.menuOffset
import com.betterrail.ui.components.pressScale
import com.betterrail.ui.components.trackPress
import com.betterrail.ui.currentLanguage
import com.betterrail.ui.navigation.RouteDetailsKey
import com.betterrail.ui.navigation.SelectStationKey
import com.betterrail.ui.navigation.SelectionType
import com.betterrail.ui.theme.BetterRailTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.ui.graphics.lerp
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.SearchBarDefaults
import androidx.compose.material3.SearchBarValue
import androidx.compose.material3.Surface
import androidx.compose.material3.rememberSearchBarState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import com.betterrail.ui.components.NavigateUpLabel

@Composable
fun SelectStationScreen(
    key: SelectStationKey,
    onClose: () -> Unit,
    onRouteReplaced: (RouteDetailsKey) -> Unit,
    /** The stations picked, for the route list that opened the picker */
    onPicked: (originId: String, destinationId: String) -> Unit = { _, _ -> },
    viewModel: SelectStationViewModel = hiltViewModel<SelectStationViewModel, SelectStationViewModel.Factory>(
        key = key.toString(),
        creationCallback = { it.create(key) },
    ),
) {
    val colors = BetterRailTheme.colors
    val language = currentLanguage()
    val query by viewModel.query.collectAsStateWithLifecycle()
    val results by viewModel.results.collectAsStateWithLifecycle()
    val recents by viewModel.recents.collectAsStateWithLifecycle()
    val recentCount by viewModel.recentCount.collectAsStateWithLifecycle()
    val loadedFavorites by viewModel.favorites.collectAsStateWithLifecycle()
    val favorites = loadedFavorites.orEmpty()
    val replacing by viewModel.replacing.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val context = LocalContext.current
    val view = LocalView.current
    val keyboard = LocalSoftwareKeyboardController.current
    val via = key.selection == SelectionType.Via
    val listState = rememberLazyListState()
    var showTrainStartInfo by remember { mutableStateOf(false) }
    var closing by remember { mutableStateOf(false) }

    // Hide the IME on frame 0 in sync with the screen's ~120ms fade-out instead of waiting for Android's ~300ms
    // default hide or NavDisplay's 450ms pop disposal. Don't clear Compose focus while the IME is visible: that
    // restarts input with TYPE_NULL and makes Gboard flash its fallback layout mid-dismissal.
    val dismissKeyboard = { view.hideImeQuickly(fallback = { keyboard?.hide() }) }

    // Back to the top whenever the search results change
    LaunchedEffect(query) { listState.scrollToItem(0) }
    SideEffect { if (viewModel.searchedQuery == query) PerfTrace.queryShown(query) }

    val pickStation: (String) -> Unit = { id ->
        if (via) {
            scope.launch {
                if (id == key.currentStationId) {
                    onClose(); return@launch
                }
                if (replacing != null) return@launch
                val replacement = try {
                    viewModel.routeVia(id)
                } catch (e: Exception) {
                    if (e is CancellationException) throw e
                    snackbar.showSnackbar(context.getString(R.string.routeDetails_changeStationSearchFailed))
                    return@launch
                }
                if (replacement != null) onRouteReplaced(replacement)
                else snackbar.showSnackbar(context.getString(R.string.routeDetails_noRouteViaStation))
            }
        } else if (!closing) {
            closing = true
            dismissKeyboard()
            scope.launch {
                val picked = viewModel.station(id)?.let { viewModel.pick(it) }
                onClose()
                picked?.let { (o, d) -> onPicked(o, d) }
            }
        }
    }

    Box(Modifier.fillMaxSize().background(colors.secondaryBackground)) {
        ThemeBackground(fade = ThemeBackgroundFade.Uniform, surface = colors.secondaryBackground)
        Column(Modifier.fillMaxSize()) {
            if (!via) {
                // RN keeps the keyboard closed for riders with favorites to pick from
                StationSearchBar(
                    query,
                    { PerfTrace.queryTyped(it); viewModel.query.value = it },
                    autoFocus = loadedFavorites?.let { it.size < 2 },
                    onBack = {
                        if (!closing) {
                            closing = true
                            dismissKeyboard()
                            onClose()
                        }
                    },
                )
            } else {
                Row(
                    Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 4.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(NavigateUpLabel), tint = colors.text)
                    }
                    Spacer(Modifier.weight(1f))
                    if (key.trainStartId != null && key.trainStartId in key.stationIds) {
                        IconButton(onClick = { showTrainStartInfo = true }) {
                            TintedIcon(Icons.Filled.Info, colors.link, 24.dp, contentDescription = stringResource(R.string.routeDetails_trainStartsHereInfoTitle))
                        }
                    }
                }
            }

            LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = 12.dp),
            ) {
                // An unmatched search falls back to recents and favorites, as RN's empty list does
                if (!via && (query.isEmpty() || results.isEmpty())) {
                    item(key = "recents") {
                        RecentSearches(recents.map { it.station }, language, onPick = { id ->
                            com.betterrail.data.telemetry.Analytics.track("recent_station_selected")
                            pickStation(id)
                        }, onHide = viewModel::removeRecent)
                    }
                    if (recentCount > 1) {
                        item(key = "favorites") {
                            FavoriteRoutes(
                                favorites = favorites,
                                language = language,
                                stationName = { viewModel.station(it)?.name(language).orEmpty() },
                                imageUri = { viewModel.station(it)?.imageUri },
                                onPick = { route ->
                                    if (!closing) {
                                        closing = true
                                        dismissKeyboard()
                                        scope.launch {
                                            val (o, d) = viewModel.pickFavorite(route)
                                            onClose()
                                            if (key.list != null) onPicked(o, d)
                                        }
                                    }
                                },
                                onRename = viewModel::renameFavorite,
                                onDelete = viewModel::deleteFavorite,
                                onReorder = viewModel::reorderFavorites,
                            )
                        }
                    }
                } else {
                    items(results, key = { it.id }) { station ->
                        val badges = buildList {
                            if (via && station.id == key.trainStartId) add("★ " + stringResource(R.string.routeDetails_trainStartsHere))
                            if (via && station.id in key.samePlatformIds) add("✓ " + stringResource(R.string.routeDetails_samePlatform))
                            else if (via && station.id in key.acrossPlatformIds) add("✓ " + stringResource(R.string.routeDetails_acrossPlatform))
                        }
                        StationCard(
                            name = station.name(language),
                            imageUri = station.imageUri,
                            onClick = { pickStation(station.id) },
                            loading = replacing == station.id,
                            badges = badges,
                            modifier = Modifier
                                .animateItem()
                                .padding(horizontal = 12.dp)
                                .padding(bottom = 12.dp)
                                .then(
                                    if (via && station.id == key.currentStationId) {
                                        Modifier.border(3.dp, colors.link, RoundedCornerShape(6.dp))
                                    } else {
                                        Modifier
                                    },
                                ),
                        )
                    }
                }
                // Keep the IME inset on the footer rather than the LazyColumn so closing the keyboard doesn't resize the
                // list and compose newly revealed cards mid-transition
                item(key = "footer") { Spacer(Modifier.windowInsetsPadding(WindowInsets.navigationBars.union(WindowInsets.ime))) }
            }
        }
    }

    if (showTrainStartInfo) {
        AlertDialog(
            onDismissRequest = { showTrainStartInfo = false },
            title = { Text(stringResource(R.string.routeDetails_trainStartsHereInfoTitle)) },
            text = { Text(stringResource(R.string.routeDetails_trainStartsHereInfo)) },
            confirmButton = { TextButton(onClick = { showTrainStartInfo = false }) { Text(stringResource(R.string.common_ok)) } },
        )
    }
}

/** M3 search bar: back on the start side closes, a pill field with clear on the end side, IME search hides the keyboard. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun StationSearchBar(query: String, onValueChange: (String) -> Unit, autoFocus: Boolean?, onBack: () -> Unit) {
    val colors = BetterRailTheme.colors
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val text = rememberTextFieldState(query)
    // This screen is the expanded search, so the bar never collapses
    val barState = rememberSearchBarState(initialValue = SearchBarValue.Expanded)
    val latestOnValueChange by rememberUpdatedState(onValueChange)
    val latestQuery by rememberUpdatedState(query)
    LaunchedEffect(text) {
        // Skips the initial value, but forwards a restored field that differs from the restored query
        snapshotFlow { text.text.toString() }.collect { if (it != latestQuery) latestOnValueChange(it) }
    }
    // Decided once, when the favorites count is known
    var focusDecided by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(autoFocus) {
        if (autoFocus == null || focusDecided) return@LaunchedEffect
        focusDecided = true
        if (autoFocus) focus.requestFocus()
    }
    // A primary-tinted pill on the page color, like M3's tonal surfaces
    val container = if (colors.isDark) lerp(colors.inputBackground, colors.primary, 0.14f) else lerp(colors.secondaryBackground, colors.primary, 0.08f)
    // label alone dips under 4.5:1 on the tinted pill
    val hint = lerp(colors.label, colors.text, 0.3f)
    val fieldColors = SearchBarDefaults.inputFieldColors(
        focusedTextColor = colors.text,
        unfocusedTextColor = colors.text,
        cursorColor = colors.primary,
        focusedLeadingIconColor = colors.primary,
        unfocusedLeadingIconColor = hint,
        focusedTrailingIconColor = hint,
        unfocusedTrailingIconColor = hint,
        focusedPlaceholderColor = hint,
        unfocusedPlaceholderColor = hint,
    )
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().padding(start = 4.dp, end = 16.dp, top = 8.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onClick = onBack) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(NavigateUpLabel), tint = colors.text)
        }
        Surface(shape = SearchBarDefaults.inputFieldShape, color = container, modifier = Modifier.weight(1f)) {
            SearchBarDefaults.InputField(
                textFieldState = text,
                searchBarState = barState,
                onSearch = { keyboard?.hide() },
                modifier = Modifier.fillMaxWidth().focusRequester(focus),
                // Autocorrect would swap unfamiliar station names for dictionary words
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
                textStyle = BetterRailTheme.skin.label(16f),
                placeholder = { Text(stringResource(R.string.selectStation_placeholder), style = BetterRailTheme.skin.label(16f)) },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = if (text.text.isNotEmpty()) {
                    {
                        IconButton(onClick = { text.clearText(); focus.requestFocus() }) {
                            Icon(Icons.Filled.Close, contentDescription = stringResource(androidx.appcompat.R.string.abc_searchview_description_clear))
                        }
                    }
                } else {
                    null
                },
                colors = fieldColors,
            )
        }
    }
}

@Composable
private fun SectionHeader(title: String, trailing: @Composable () -> Unit = {}) {
    val colors = BetterRailTheme.colors
    Column(Modifier.padding(horizontal = 12.dp)) {
        Row(Modifier.fillMaxWidth().padding(bottom = 4.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = BetterRailTheme.skin.subheading(16f, FontWeight.Medium), color = colors.text.copy(alpha = 0.8f))
            trailing()
        }
        Box(Modifier.fillMaxWidth().height(0.5.dp).background(if (colors.isDark) Color(0xFF3A3A3C) else Color(0xFFD3D3D3)))
    }
}

/** The six latest picks, most recent first, as photo tiles (recent-searches-box.tsx). */
@Composable
private fun RecentSearches(
    stations: List<com.betterrail.data.stations.Station>,
    language: AppLanguage,
    onPick: (String) -> Unit,
    onHide: (String) -> Unit,
) {
    val colors = BetterRailTheme.colors
    Column {
        SectionHeader(stringResource(R.string.selectStation_recentSearches))
        if (stations.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(top = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                TintedIcon(Icons.Filled.Search, colors.dim.copy(alpha = 0.8f), 64.dp, Modifier.padding(bottom = 8.dp))
                Text(
                    stringResource(R.string.selectStation_instructions),
                    color = colors.dim,
                    style = BetterRailTheme.skin.label(16f),
                    textAlign = TextAlign.Center,
                    modifier = Modifier.width(220.dp),
                )
            }
            return
        }
        LazyRow(
            contentPadding = PaddingValues(start = 12.dp, end = 16.dp, top = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(stations, key = { it.id }) { station ->
                var menu by remember { mutableStateOf(false) }
                val press = remember { PressPosition() }
                val holdRipple = remember { MutableInteractionSource() }
                Column(
                    Modifier.animateItem().trackPress(press).pressScale({ onPick(station.id) }, { menu = true }, holdRipple = holdRipple),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(
                        Modifier.size(175.dp, 125.dp).clip(RoundedCornerShape(6.dp)).background(colors.inputPlaceholderBackground)
                            .indication(holdRipple, ripple(color = if (station.imageUri != null) Color.White else colors.text)),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (station.imageUri != null) {
                            AsyncImage(station.imageUri, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        } else {
                            TintedIcon(R.drawable.ic_railway_station, colors.dim, 48.dp)
                        }
                    }
                    Text(station.name(language), style = BetterRailTheme.skin.subheading(16f, FontWeight.Normal), color = colors.text, modifier = Modifier.padding(top = 4.dp))
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, offset = press.menuOffset()) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.selectStation_hide), color = colors.destroy) },
                            onClick = { menu = false; onHide(station.id) },
                        )
                    }
                }
            }
        }
    }
}

/** Saved routes with rename, delete and drag-to-reorder (favorite-routes.tsx). */
@Composable
private fun FavoriteRoutes(
    favorites: List<FavoriteRoute>,
    language: AppLanguage,
    stationName: (String) -> String,
    imageUri: (String) -> String?,
    onPick: (FavoriteRoute) -> Unit,
    onRename: (String, String) -> Unit,
    onDelete: (String) -> Unit,
    onReorder: (List<String>) -> Unit,
) {
    val colors = BetterRailTheme.colors
    val haptics = rememberHaptics()
    var editing by remember { mutableStateOf(false) }
    val canReorder = favorites.size > 1
    // One list for the whole session, so a second drag moves the rows the first one left
    val order = remember { mutableStateListOf<FavoriteRoute>() }
    var dragging by remember { mutableStateOf<String?>(null) }
    val latestFavorites by rememberUpdatedState(favorites)
    LaunchedEffect(favorites) {
        if (dragging == null) {
            order.clear()
            order.addAll(favorites)
        }
    }
    var dragOffset by remember { mutableFloatStateOf(0f) }
    var rowHeight by remember { mutableIntStateOf(0) }
    val gap = with(androidx.compose.ui.platform.LocalDensity.current) { 16.dp.toPx() }

    Column(Modifier.padding(top = 18.dp)) {
        SectionHeader(stringResource(R.string.favorites_title)) {
            if (editing && canReorder) {
                TextButton(onClick = { editing = false }) {
                    Text(stringResource(R.string.common_done), style = BetterRailTheme.skin.button(16f, FontWeight.SemiBold), color = colors.link)
                }
            }
        }
        if (favorites.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                TintedIcon(Icons.Filled.Star, colors.dim.copy(alpha = 0.75f), 64.dp, Modifier.padding(bottom = 8.dp))
                Text(stringResource(R.string.favorites_empty), color = colors.dim)
                Text(stringResource(R.string.favorites_emptyDescription), color = colors.dim, style = BetterRailTheme.skin.label(14f), textAlign = TextAlign.Center)
            }
            return
        }
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            order.forEachIndexed { index, route ->
                key(route.id) {
                    val isDragged = dragging == route.id
                    FavoriteRouteBox(
                        route = route,
                        originName = stationName(route.originId),
                        destinationName = stationName(route.destinationId),
                        imageUri = imageUri(route.originId),
                        editing = editing && canReorder,
                        canReorder = canReorder,
                        onClick = { onPick(route) },
                        onStartReorder = { editing = true },
                        onRename = { onRename(route.id, it) },
                        onDelete = { onDelete(route.id) },
                        handleModifier = Modifier.pointerInput(route.id) {
                            detectVerticalDragGestures(
                                onDragStart = {
                                    dragging = route.id
                                    dragOffset = 0f
                                    haptics.perform(HapticFeedbackType.GestureThresholdActivate)
                                },
                                onVerticalDrag = { change, dy ->
                                    change.consume()
                                    dragOffset += dy
                                    val i = order.indexOfFirst { it.id == route.id }
                                    val step = rowHeight + gap
                                    if (dragOffset > step / 2 && i < order.lastIndex) {
                                        order.add(i + 1, order.removeAt(i)); dragOffset -= step
                                        haptics.perform(HapticFeedbackType.SegmentTick)
                                    } else if (dragOffset < -step / 2 && i > 0) {
                                        order.add(i - 1, order.removeAt(i)); dragOffset += step
                                        haptics.perform(HapticFeedbackType.SegmentTick)
                                    }
                                },
                                onDragEnd = {
                                    dragging = null
                                    dragOffset = 0f
                                    if (order.map { it.id } != latestFavorites.map { it.id }) onReorder(order.map { it.id })
                                },
                                onDragCancel = { dragging = null; dragOffset = 0f },
                            )
                        },
                        modifier = Modifier
                            .onSizeChanged { rowHeight = it.height }
                            .zIndex(if (isDragged) 1f else 0f)
                            .graphicsLayer {
                                translationY = if (isDragged) dragOffset else 0f
                                val s = if (isDragged) 1.03f else 1f
                                scaleX = s; scaleY = s
                            },
                    )
                }
            }
        }
    }
}

@Composable
private fun FavoriteRouteBox(
    route: FavoriteRoute,
    originName: String,
    destinationName: String,
    imageUri: String?,
    editing: Boolean,
    canReorder: Boolean,
    onClick: () -> Unit,
    onStartReorder: () -> Unit,
    onRename: (String) -> Unit,
    onDelete: () -> Unit,
    handleModifier: Modifier,
    modifier: Modifier = Modifier,
) {
    val colors = BetterRailTheme.colors
    var menu by remember { mutableStateOf(false) }
    // Saveable: an open rename (and its text) or delete prompt survives a process death
    var renaming by rememberSaveable { mutableStateOf(false) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }
    val press = remember { PressPosition() }
    val holdRipple = remember { MutableInteractionSource() }
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier
            .fillMaxWidth()
            .trackPress(press)
            .pressScale(if (editing) null else onClick, if (editing) null else ({ menu = true }), holdRipple = holdRipple)
            .clip(shape)
            .indication(holdRipple, ripple(color = Color.White)),
    ) {
        AsyncImage(
            imageUri,
            null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.matchParentSize().then(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Modifier.blur(6.dp) else Modifier),
        )
        Box(Modifier.matchParentSize().background(Color(0xFF111111).copy(alpha = 0.6f)))
        Column(Modifier.padding(12.dp)) {
            route.label?.let {
                Text(it, style = BetterRailTheme.skin.subheading(20f, FontWeight.Bold), color = colors.whiteText, modifier = Modifier.padding(bottom = 8.dp))
            }
            val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
            // The line joins the two circles behind the rows, which sit 12dp apart
            Column(
                Modifier.drawBehind {
                    val x = if (rtl) size.width - 7.dp.toPx() else 7.dp.toPx()
                    val rowCenter = (size.height - 12.dp.toPx()) / 4
                    drawLine(Color(0xFFD3D3D3), Offset(x, rowCenter), Offset(x, size.height - rowCenter), 2.5.dp.toPx())
                },
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                StationLine(originName, origin = true)
                StationLine(destinationName, origin = false)
            }
        }
        if (editing) {
            Column(
                handleModifier.align(Alignment.CenterEnd).width(56.dp).padding(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                repeat(3) { Box(Modifier.size(20.dp, 2.5.dp).background(colors.whiteText.copy(alpha = 0.85f), RoundedCornerShape(2.dp))) }
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, offset = press.menuOffset()) {
            DropdownMenuItem(
                text = { Text(stringResource(if (route.label != null) R.string.favorites_changeLabel else R.string.favorites_addLabel)) },
                onClick = { menu = false; renaming = true },
            )
            if (canReorder) DropdownMenuItem(text = { Text(stringResource(R.string.favorites_reorder)) }, onClick = { menu = false; onStartReorder() })
            DropdownMenuItem(text = { Text(stringResource(R.string.favorites_delete), color = colors.destroy) }, onClick = { menu = false; confirmDelete = true })
        }
    }
    if (renaming) {
        var text by rememberSaveable { mutableStateOf(route.label.orEmpty()) }
        AlertDialog(
            onDismissRequest = { renaming = false },
            title = { Text(stringResource(R.string.favorites_renamePromptTitle)) },
            text = {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    singleLine = true,
                    placeholder = { Text(stringResource(R.string.favorites_renamePromptPlaceholder)) },
                )
            },
            confirmButton = { TextButton(onClick = { onRename(text); renaming = false }) { Text(stringResource(R.string.common_save)) } },
            dismissButton = { TextButton(onClick = { renaming = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.favorites_delete)) },
            text = { Text(stringResource(R.string.common_areYouSure)) },
            confirmButton = { TextButton(onClick = { onDelete(); confirmDelete = false }) { Text(stringResource(R.string.common_delete), color = colors.destroy) } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}

@Composable
private fun StationLine(name: String, origin: Boolean) {
    val colors = BetterRailTheme.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier
                .size(14.dp)
                .background(if (origin) colors.secondary else Color.White, CircleShape)
                .border(2.dp, if (origin) Color.White else Color(0xFFD3D3D3), CircleShape),
        )
        Text(
            name,
            style = BetterRailTheme.skin.subheading(16.5f, FontWeight.Medium).copy(
                shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = 0.5f), blurRadius = 12f),
            ),
            color = colors.whiteText,
            modifier = Modifier.padding(start = 8.dp),
        )
    }
}

/**
 * Animates the IME out over [durationMs] via [android.view.WindowInsetsController.controlWindowInsetsAnimation] on
 * API 30+ so dismissal finishes alongside the screen's pop fade instead of lingering for Android's ~300ms default.
 * Falls back to [fallback] on API < 30, when the IME isn't visible yet (e.g. a queued show), or if control is denied.
 */
internal fun View.hideImeQuickly(durationMs: Long = 120L, fallback: () -> Unit) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
        fallback()
        return
    }
    val rootInsets = ViewCompat.getRootWindowInsets(this)
    if (rootInsets == null || !rootInsets.isVisible(WindowInsetsCompat.Type.ime())) {
        // Still run fallback to cancel a show(ime()) that was queued before root insets reported visible
        fallback()
        return
    }
    val insetsController = windowInsetsController ?: run {
        fallback()
        return
    }
    // Material 3's EmphasizedAccelerate exit curve
    val easing = PathInterpolator(0.3f, 0f, 0.8f, 0.15f)
    insetsController.controlWindowInsetsAnimation(
        android.view.WindowInsets.Type.ime(),
        durationMs,
        easing,
        null,
        object : WindowInsetsAnimationControlListener {
            private var animator: ValueAnimator? = null

            override fun onReady(controller: WindowInsetsAnimationController, types: Int) {
                val startBottom = controller.currentInsets.bottom
                val endBottom = controller.hiddenStateInsets.bottom
                if (startBottom <= endBottom) {
                    controller.finish(false)
                    return
                }
                animator = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = durationMs
                    interpolator = LinearInterpolator()
                    addUpdateListener { anim ->
                        if (controller.isFinished || controller.isCancelled) return@addUpdateListener
                        val raw = anim.animatedValue as Float
                        val eased = easing.getInterpolation(raw)
                        val bottom = (startBottom + (endBottom - startBottom) * eased).toInt().coerceIn(endBottom, startBottom)
                        controller.setInsetsAndAlpha(
                            Insets.of(0, 0, 0, bottom),
                            (1f - eased).coerceIn(0f, 1f),
                            raw,
                        )
                    }
                    addListener(object : AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: Animator) {
                            if (!controller.isFinished && !controller.isCancelled) {
                                controller.finish(false)
                            }
                        }
                    })
                    start()
                }
            }

            override fun onFinished(controller: WindowInsetsAnimationController) {
                animator?.cancel()
                animator = null
            }

            override fun onCancelled(controller: WindowInsetsAnimationController?) {
                animator?.cancel()
                animator = null
                // Fall back only when control was never granted; cancellation after onReady means another
                // insets request (such as reopening the keyboard) intentionally took over
                if (controller == null) fallback()
            }
        },
    )
}

