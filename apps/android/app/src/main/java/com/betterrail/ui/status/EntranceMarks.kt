package com.betterrail.ui.status

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.appcompat.content.res.AppCompatResources
import androidx.compose.ui.graphics.toArgb
import androidx.core.content.res.ResourcesCompat
import androidx.core.graphics.createBitmap
import com.betterrail.R
import com.betterrail.data.status.OpenBadge
import com.betterrail.data.status.ServiceStatusLevel
import kotlin.math.ceil
import kotlin.math.max

/** The pictures of an entrance on the map: its door in the colour of its state, and the label that says it. */
internal class EntranceMarks(private val context: Context, private val isDark: Boolean) {
    private val density = context.resources.displayMetrics.density

    private fun dp(value: Float) = value * density

    private fun level(badge: OpenBadge?) = when (badge) {
        OpenBadge.Open -> ServiceStatusLevel.GoodService
        OpenBadge.ClosingSoon -> ServiceStatusLevel.MinorDelays
        OpenBadge.Closed -> ServiceStatusLevel.SevereDelays
        null -> ServiceStatusLevel.Unknown
    }

    private fun picture(width: Float, height: Float, draw: Canvas.() -> Unit): Bitmap =
        createBitmap(ceil(width).toInt(), ceil(height).toInt()).also {
            // MapLibre goes by it for the size
            it.density = context.resources.displayMetrics.densityDpi
            Canvas(it).draw()
        }

    private fun fill(color: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color
        setShadowLayer(dp(3f), 0f, dp(1f), 0x40000000)
    }

    fun door(badge: OpenBadge?): Bitmap {
        val size = dp(30f)
        return picture(size, size) {
            drawCircle(size / 2, size / 2, dp(12f), fill(0xFFFFFFFF.toInt()))
            drawCircle(size / 2, size / 2, dp(10.5f), Paint(Paint.ANTI_ALIAS_FLAG).apply { color = statusLevelColor(level(badge), dark = false).toArgb() })
            AppCompatResources.getDrawable(context, R.drawable.symbol_door)?.mutate()?.apply {
                setTint(0xFFFFFFFF.toInt())
                val (near, far) = dp(8.5f).toInt() to dp(21.5f).toInt()
                setBounds(near, near, far, far)
                draw(this@picture)
            }
        }
    }

    fun label(mark: EntranceMark): Bitmap {
        val scaled = context.resources.configuration.fontScale.coerceAtMost(1.3f)
        fun text(font: Int, size: Float, color: Int) = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = ResourcesCompat.getFont(context, font)
            textSize = dp(size * scaled)
            this.color = color
        }
        val rows = listOfNotNull(
            mark.name to text(R.font.heebo_bold, 13f, if (isDark) 0xFFFFFFFF.toInt() else 0xFF1C1C1E.toInt()),
            mark.state?.let { it to text(R.font.heebo_medium, 12f, statusLevelInk(level(mark.badge), isDark).toArgb()) },
        )
        val inner = ceil(rows.maxOf { (words, paint) -> Layout.getDesiredWidth(words, paint) }).coerceAtMost(dp(LabelSide.TEXT)).toInt()
        val laid = rows.map { (words, paint) ->
            StaticLayout.Builder.obtain(words, 0, words.length, paint, inner).setIncludePad(false).setLineSpacing(0f, 0.95f).build()
        }
        val room = dp(4f)
        val width = max(inner + 2 * dp(LabelSide.PADDING), dp(40f)) + 2 * room
        return picture(width, laid.sumOf { it.height } + 2 * dp(6f) + 2 * room) {
            drawRoundRect(RectF(room, room, width - room, this.height - room), dp(11f), dp(11f), fill(if (isDark) 0xFF2C2C2E.toInt() else 0xFFFFFFFF.toInt()))
            translate(room + dp(LabelSide.PADDING), room + dp(6f))
            for (layout in laid) {
                layout.draw(this)
                translate(0f, layout.height.toFloat())
            }
        }
    }
}
