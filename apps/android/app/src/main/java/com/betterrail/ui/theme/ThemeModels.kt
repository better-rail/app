package com.betterrail.ui.theme

import androidx.annotation.FontRes
import androidx.compose.ui.graphics.Color

/**
 * A single-weight theme font for headings or labels. `licensedAsset` names an optional font under
 * app/licensed-fonts; without it `res` (Heebo) stands in at its own size. `scale` shrinks wide fonts to Heebo's space.
 */
data class ThemeFont(@param:FontRes val res: Int, val scale: Float = 1f, val licensedAsset: String? = null)

/** A display font for route times, sized against Heebo's 24sp route card times. */
data class ThemeTimeFont(
    @param:FontRes val res: Int,
    val size: Float,
    val letterSpacing: Float = 0f,
    /** Wider than Heebo, so the route card shortens its dashed lines */
    val compact: Boolean = false,
    val licensedAsset: String? = null,
)

/** The colors a theme replaces; unset ones keep the base appearance's tokens. */
data class ThemeColorOverrides(
    val primary: Color,
    val primaryLighter: Color,
    val primaryDarker: Color,
    val secondary: Color,
    val secondaryLighter: Color,
    val link: Color,
    val background: Color,
    val secondaryBackground: Color,
    val tertiaryBackground: Color,
    val modalBackground: Color,
    val inputBackground: Color,
    val inputPlaceholderBackground: Color,
    val text: Color,
    val label: Color,
    val placeholder: Color,
    val separator: Color,
    val dim: Color,
    val dimmer: Color,
    val accentText: Color?,
)

/** `delay` replaces the standard red of delay badges and delayed times. */
data class ThemeAppearance(val colors: ThemeColorOverrides, val delay: Color?)

data class ThemeDefinition(
    val light: ThemeAppearance,
    val dark: ThemeAppearance,
    val timeFont: ThemeTimeFont?,
    val headingFont: ThemeFont?,
    val subheadingFont: ThemeFont?,
    val stopNameFont: ThemeFont?,
    val labelFont: ThemeFont?,
    val buttonFont: ThemeFont?,
)
