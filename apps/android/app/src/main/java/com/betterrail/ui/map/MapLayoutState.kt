package com.betterrail.ui.map

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.vector.ImageVector
import com.betterrail.data.routes.DateType
import com.betterrail.data.routes.RouteItem
import com.betterrail.ui.navigation.RouteDetailsKey
import java.time.LocalDateTime

/** A button, or a menu when it has items, in the strip over the map (iOS: BarAction) */
class BarAction(
    val id: String,
    val title: String,
    val icon: ImageVector? = null,
    val enabled: Boolean = true,
    val menu: List<BarAction> = emptyList(),
    val onClick: () -> Unit = {},
)

/** Start Ride, which the map floats over its bottom corner rather than the card holding it (iOS: StripStartRide) */
class StripStartRide(
    val routeId: String,
    val loading: Boolean,
    val enabled: Boolean,
    val onStart: () -> Unit,
    /** Returns why the ride can't start, for the note over the button; null when the tap was answered another way */
    val onDisabledTap: () -> String?,
)

/** A search whose next train the map draws: the planner's, or an open route list's */
data class MapSearch(val originId: String, val destinationId: String, val time: LocalDateTime, val dateType: DateType)

/**
 * A wide window (an unfolded foldable, a tablet): the map fills it and the app floats over it in a card. The screens in
 * the card tell the map what to draw and hand it their actions. (iOS: MapRoot and SideStrip)
 */
@Stable
class MapLayoutState {
    /** The map shows beside the card, so screens put their actions in the strip over it rather than in their own bar */
    var showsStrip by mutableStateOf(false)
        internal set

    var actions by mutableStateOf<List<BarAction>>(emptyList())
        private set
    var startRide by mutableStateOf<StripStartRide?>(null)
        private set
    private var owner: Any? = null

    /** The routes the open route details show, which the map draws */
    val routes = mutableStateMapOf<RouteDetailsKey, RouteItem>()

    /** The planner's trip */
    var planned by mutableStateOf<MapSearch?>(null)

    /** [owner] is the screen: one leaving after the next arrived doesn't take the next one's actions with it */
    fun setActions(owner: Any, actions: List<BarAction>, startRide: StripStartRide? = null) {
        this.owner = owner
        this.actions = actions
        this.startRide = startRide
    }

    fun clearActions(owner: Any) {
        if (this.owner != owner) return
        this.owner = null
        actions = emptyList()
        startRide = null
    }
}

/** Set in the map layout only */
val LocalMapLayout = staticCompositionLocalOf<MapLayoutState?> { null }
