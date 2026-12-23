package com.betterrail.ui.settings

import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.contentDescription
import android.appwidget.AppWidgetProviderInfo
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.widget.FrameLayout
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.glance.appwidget.composeForPreview
import com.betterrail.R
import com.betterrail.ui.theme.BetterRailTheme
import com.betterrail.widget.WidgetFamily
import com.betterrail.widget.WidgetPreview
import kotlinx.coroutines.launch

// The card scales the widget down from its preview size, as the RN previews were drawn small
private class WidgetOption(val family: WidgetFamily, val title: Int, val description: Int) {
    val size: DpSize get() = family.previewSize
}

private val Options = listOf(
    WidgetOption(WidgetFamily.Compact, R.string.settings_widgetSizeCompact, R.string.settings_widgetCompactDesc),
    WidgetOption(WidgetFamily.Wide, R.string.settings_widgetSizeWide, R.string.settings_widgetWideDesc),
    WidgetOption(WidgetFamily.Large, R.string.settings_widgetSizeLarge, R.string.settings_widgetLargeDesc),
)

private val PreviewHeight = 214.dp

/** Settings' widget size picker (RN WidgetPreviewModal): a carousel of the three widgets showing the rider's route. */
@Composable
fun WidgetPickerDialog(originId: String, destinationId: String, onClose: () -> Unit, onPin: (WidgetFamily) -> Unit) {
    val colors = BetterRailTheme.colors
    val cardWidth = minOf(LocalConfiguration.current.screenWidthDp.dp - 48.dp, 340.dp)
    val pager = rememberPagerState { Options.size }
    val scope = rememberCoroutineScope()
    // The card sets its own width; the platform's default dialog width would clip it on narrow phones
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(shape = RoundedCornerShape(12.dp), color = colors.modalBackground, shadowElevation = 6.dp) {
            Column(Modifier.width(cardWidth + 32.dp).padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    stringResource(R.string.settings_chooseWidgetSize),
                    style = BetterRailTheme.skin.label(18f, FontWeight.SemiBold),
                    color = colors.text,
                    modifier = Modifier.padding(bottom = 8.dp),
                )
                // All three stay composed, so each preview draws once when the dialog opens instead of on every swipe
                HorizontalPager(pager, modifier = Modifier.width(cardWidth).height(300.dp), beyondViewportPageCount = Options.size) { page ->
                    val option = Options[page]
                    Column(Modifier.width(cardWidth).padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Box(Modifier.fillMaxWidth().height(PreviewHeight).padding(bottom = 8.dp), contentAlignment = Alignment.Center) {
                            WidgetPreviewImage(option, originId, destinationId, cardWidth)
                        }
                        Text(stringResource(option.title), style = BetterRailTheme.skin.label(15f, FontWeight.SemiBold), color = colors.text)
                        Text(
                            stringResource(option.description),
                            style = BetterRailTheme.skin.label(12f),
                            color = colors.label,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                        )
                    }
                }
                Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Options.indices.forEach { index ->
                        val active = pager.currentPage == index
                        val title = stringResource(Options[index].title)
                        val width by animateDpAsState(if (active) 16.dp else 6.dp, label = "dot")
                        val color by animateColorAsState(if (active) colors.primary else colors.separator, label = "dotColor")
                        Box(
                            Modifier.size(width, 6.dp).clip(CircleShape).background(color)
                                .clickable { scope.launch { pager.animateScrollToPage(index) } }
                                .semantics {
                                    contentDescription = title
                                    selected = active
                                },
                        )
                    }
                }
                Row(
                    Modifier.fillMaxWidth().padding(top = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TextButton(onClick = onClose) { Text(stringResource(R.string.common_cancel), style = BetterRailTheme.skin.label(15f, FontWeight.Medium), color = colors.label) }
                    Button(
                        onClick = { onPin(Options[pager.currentPage].family) },
                        shape = RoundedCornerShape(8.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.primary, contentColor = colors.whiteText),
                    ) { Text(stringResource(R.string.common_select), style = BetterRailTheme.skin.label(15f, FontWeight.SemiBold)) }
                }
            }
        }
    }
}

/** The real widget (the same Glance layout the home screen gets) drawn with sample trains for the route. */
@Composable
private fun WidgetPreviewImage(option: WidgetOption, originId: String, destinationId: String, cardWidth: androidx.compose.ui.unit.Dp) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val bitmap by produceState<Bitmap?>(null, option, originId, destinationId) {
        value = runCatching { render(context, option, originId, destinationId, density.density) }
            .onFailure { android.util.Log.w("Widgets", "Preview failed to draw", it) }.getOrNull()
    }
    val scale = minOf(cardWidth / option.size.width, PreviewHeight / option.size.height, if (option.family == WidgetFamily.Compact) 150f / 170f else 1f)
    val image = bitmap ?: return
    Image(
        image.asImageBitmap(),
        contentDescription = stringResource(option.title),
        modifier = Modifier.size(option.size.width * scale, option.size.height * scale).clip(RoundedCornerShape(16.dp)),
    )
}

private suspend fun render(context: Context, option: WidgetOption, originId: String, destinationId: String, density: Float): Bitmap {
    // One composition pass: compose() runs a whole Glance session, waiting on its 5 Hz frame clock and its state store
    val views = WidgetPreview(option.family, originId, destinationId).composeForPreview(context, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN)
    val width = (option.size.width.value * density).toInt()
    val height = (option.size.height.value * density).toInt()
    // Not the activity: AppCompat's inflater swaps in views RemoteViews can't drive
    val host = context.applicationContext
    val parent = FrameLayout(host)
    val view = views.apply(host, parent)
    view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
    view.layout(0, 0, width, height)
    return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
}
