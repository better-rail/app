package com.betterrail.alarm

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.content.res.ResourcesCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.betterrail.R
import com.betterrail.data.ride.AppLanguages
import com.betterrail.liveride.SemanticColorCompat

/**
 * The full-screen alarm, shown over the lock screen while the alarm rings. Native rather than
 * React Native, so it appears right away even when the app wasn't running.
 */
class ArrivalAlarmActivity : Activity() {
    private val finishWhenStopped: () -> Unit = { runOnUiThread { finish() } }
    private val handler = Handler(Looper.getMainLooper())
    private var clock: TextView? = null
    private var titleView: TextView? = null
    private val tick = object : Runnable {
        override fun run() {
            clock?.text = formatNow()
            handler.postDelayed(this, 1_000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOverLockScreen()

        // A late tap on the notification, after the alarm stopped.
        val state = ArrivalAlarmStore.load(this)
        val title = intent.getStringExtra(ArrivalAlarmService.EXTRA_TITLE)
        if (!ArrivalAlarmService.isRinging || state == null || title == null) {
            finish()
            return
        }

        ArrivalAlarmService.stopListeners.add(finishWhenStopped)
        setContentView(buildContent(title, state.stopTextIn(AppLanguages.current(this).code)))
    }

    // singleInstance: a later stop's alarm comes here while this one is open
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.getStringExtra(ArrivalAlarmService.EXTRA_TITLE)?.let { titleView?.text = it }
    }

    override fun onResume() {
        super.onResume()
        if (!ArrivalAlarmService.isRinging) finish()
        handler.post(tick)
    }

    override fun onPause() {
        handler.removeCallbacks(tick)
        super.onPause()
    }

    override fun onDestroy() {
        ArrivalAlarmService.stopListeners.remove(finishWhenStopped)
        super.onDestroy()
    }

    private fun showOverLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.statusBarColor = BACKGROUND_TOP
        window.navigationBarColor = BACKGROUND_BOTTOM
    }

    private fun buildContent(titleText: String, stopText: String): LinearLayout {
        val heebo = font(R.font.heebo_regular)
        val heeboBold = font(R.font.heebo_bold)

        val icon = ImageView(this).apply {
            setImageResource(R.drawable.arrival_alarm_icon)
            setColorFilter(ICON)
            layoutParams = LinearLayout.LayoutParams(dp(72), dp(72)).apply { bottomMargin = dp(24) }
        }

        val time = TextView(this).apply {
            text = formatNow()
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 72f)
            typeface = heebo
            gravity = Gravity.CENTER
        }
        clock = time

        val title = TextView(this).also { titleView = it }.apply {
            text = titleText
            setTextColor(Color.WHITE)
            alpha = 0.85f
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 24f)
            typeface = heeboBold
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(8) }
        }

        val stop = Button(this).apply {
            text = stopText
            isAllCaps = false
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            typeface = heeboBold
            stateListAnimator = null
            background = GradientDrawable().apply {
                setColor(BUTTON)
                cornerRadius = dp(40).toFloat()
            }
            minHeight = dp(80)
            layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(24) }
            setOnClickListener {
                ArrivalAlarmService.stopRinging()
                finish()
            }
        }

        // The clock and title scroll when they don't fit (landscape, a large font); Stop always stays on screen below them
        val details = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            addView(icon)
            addView(time)
            addView(title)
        }
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            addView(details, FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f)
        }

        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(BACKGROUND_TOP, BACKGROUND_BOTTOM))
            addView(scroll)
            addView(stop)
            // Drawn edge to edge on Android 15+: clear of the status and navigation bars and any cutout
            ViewCompat.setOnApplyWindowInsetsListener(this) { view, insets ->
                val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
                view.setPadding(dp(32) + bars.left, dp(32) + bars.top, dp(32) + bars.right, dp(32) + bars.bottom)
                insets
            }
        }
    }

    /** The time on the app's clock rule (RN resolveUse12HourClock), not only the device's */
    private fun formatNow(): String = com.betterrail.data.time.DateFormatting.time(java.time.LocalDateTime.now(), AppLanguages.use12HourClock(this))

    private fun font(id: Int): Typeface = try {
        ResourcesCompat.getFont(this, id)
    } catch (e: Exception) {
        null
    } ?: Typeface.DEFAULT

    private fun dp(value: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    companion object {
        // The app's blues: primary for the button, its lighter tint for the icon, on a deep navy.
        private const val BUTTON = SemanticColorCompat.BRAND_COLOR
        private const val ICON = 0xFF47A0FF.toInt()
        private const val BACKGROUND_TOP = 0xFF0D2550.toInt()
        private const val BACKGROUND_BOTTOM = 0xFF061233.toInt()
    }
}
