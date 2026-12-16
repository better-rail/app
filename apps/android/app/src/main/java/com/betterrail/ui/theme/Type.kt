package com.betterrail.ui.theme

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.betterrail.R

val Heebo = FontFamily(
    Font(R.font.heebo_light, FontWeight.Light),
    Font(R.font.heebo_regular, FontWeight.Normal),
    Font(R.font.heebo_medium, FontWeight.Medium),
    // Heebo ships no SemiBold; Medium is the closest cut below Bold
    Font(R.font.heebo_medium, FontWeight.SemiBold),
    Font(R.font.heebo_bold, FontWeight.Bold),
    Font(R.font.heebo_extrabold, FontWeight.ExtraBold),
    Font(R.font.heebo_black, FontWeight.Black),
)

private val base = Typography()

/** M3 type scale with Heebo, so stock components match the app's text. */
val BetterRailTypography = Typography(
    displayLarge = base.displayLarge.copy(fontFamily = Heebo),
    displayMedium = base.displayMedium.copy(fontFamily = Heebo),
    displaySmall = base.displaySmall.copy(fontFamily = Heebo),
    headlineLarge = base.headlineLarge.copy(fontFamily = Heebo, fontWeight = FontWeight.Bold),
    headlineMedium = base.headlineMedium.copy(fontFamily = Heebo, fontWeight = FontWeight.Bold),
    headlineSmall = base.headlineSmall.copy(fontFamily = Heebo, fontWeight = FontWeight.Bold),
    titleLarge = base.titleLarge.copy(fontFamily = Heebo, fontWeight = FontWeight.Bold),
    titleMedium = base.titleMedium.copy(fontFamily = Heebo),
    titleSmall = base.titleSmall.copy(fontFamily = Heebo),
    bodyLarge = TextStyle(fontFamily = Heebo, fontSize = 16.sp, lineHeight = 22.sp),
    bodyMedium = base.bodyMedium.copy(fontFamily = Heebo),
    bodySmall = base.bodySmall.copy(fontFamily = Heebo),
    labelLarge = base.labelLarge.copy(fontFamily = Heebo),
    labelMedium = base.labelMedium.copy(fontFamily = Heebo),
    labelSmall = base.labelSmall.copy(fontFamily = Heebo),
)
