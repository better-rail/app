package com.betterrail.widget

import android.app.Activity
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.GlanceAppWidgetReceiver

/** The three widgets the launcher lists; their receivers and config screens keep the RN class names. */
enum class WidgetFamily(
    /** RN `WidgetFamily` key, also the analytics value */
    val key: String,
    /** The host of the widget's `betterrail://` link (RN `getWidgetType`) */
    val linkHost: String,
    val analyticsProperty: String,
    /** A typical placed size, which previews lay out at so each kind shows its own layout */
    val previewSize: DpSize,
    /** The RN provider's intent action prefix (RN WidgetSize) */
    private val legacyActionPrefix: String,
    /** The layout when the launcher doesn't tell the widget's size */
    val defaultLayout: WidgetLayout,
) {
    Compact("compact", "modern_widget2x2", "widget_compact", DpSize(170.dp, 170.dp), "com.betterrail.widget.modern.compact", WidgetLayout.Compact),
    Wide("wide", "modern_widget4x2", "widget_wide", DpSize(340.dp, 170.dp), "com.betterrail.widget.modern.compact4x2", WidgetLayout.Wide),
    Large("large", "modern_widget4x3", "widget_large", DpSize(340.dp, 340.dp), "com.betterrail.widget.modern.compact4x3", WidgetLayout.Large);

    /**
     * Sizes around [previewSize] for the launcher's previews: it lays a preview out at its own cell size and picks the
     * largest of these that fits. Eight widths by two heights, within RemoteViews' limit of 16.
     */
    val previewSizes: List<DpSize>
        get() = listOf(0.8f, 1f).flatMap { h ->
            listOf(0.8f, 0.87f, 0.94f, 1f, 1.05f, 1.1f, 1.15f, 1.2f).map { w -> DpSize(previewSize.width * w, previewSize.height * h) }
        }

    /** An action of the RN widget's own tap targets, e.g. `ACTION_ROUTE_REVERSAL`. */
    fun legacyAction(name: String) = "$legacyActionPrefix.$name"

    val receiver: Class<out GlanceAppWidgetReceiver>
        get() = when (this) {
            Compact -> ModernCompactWidget2x2Provider::class.java
            Wide -> ModernCompactWidget4x2Provider::class.java
            Large -> ModernCompactWidget4x3Provider::class.java
        }

    val configActivity: Class<out Activity>
        get() = when (this) {
            Compact -> CompactWidget2x2ConfigActivity::class.java
            Wide -> CompactWidget4x2ConfigActivity::class.java
            Large -> CompactWidget4x3ConfigActivity::class.java
        }
}
