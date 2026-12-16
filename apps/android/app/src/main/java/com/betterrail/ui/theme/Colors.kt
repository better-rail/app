package com.betterrail.ui.theme

import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color

/** The app's color tokens, named after `apps/mobile/src/theme/themes.ts`. */
@Immutable
data class BetterRailColors(
    val isDark: Boolean,
    /** Set while a city theme with its own colors is applied. */
    val hasOwnColors: Boolean,
    val background: Color,
    val secondaryBackground: Color,
    val tertiaryBackground: Color,
    val modalBackground: Color,
    val primary: Color,
    val accentText: Color,
    val primaryLighter: Color,
    val primaryDarker: Color,
    val secondary: Color,
    val secondaryLighter: Color,
    val inputBackground: Color,
    val text: Color,
    val label: Color,
    val placeholder: Color,
    val whiteText: Color,
    val inputPlaceholderBackground: Color,
    val disabled: Color,
    val link: Color,
    val separator: Color,
    val success: Color,
    val destroy: Color,
    val dim: Color,
    val dimmer: Color,
    val error: Color,
    val yellow: Color,
    val grey: Color,
    val greenText: Color,
    val greenBackground: Color,
    val contrastedGreenBackground: Color,
    val stop: Color,
    val voucherText: Color,
    val voucherBackground: Color,
    val voucherBorder: Color,
) {
    fun withOverrides(o: ThemeColorOverrides) = copy(
        hasOwnColors = true,
        primary = o.primary,
        primaryLighter = o.primaryLighter,
        primaryDarker = o.primaryDarker,
        secondary = o.secondary,
        secondaryLighter = o.secondaryLighter,
        link = o.link,
        background = o.background,
        secondaryBackground = o.secondaryBackground,
        tertiaryBackground = o.tertiaryBackground,
        modalBackground = o.modalBackground,
        inputBackground = o.inputBackground,
        inputPlaceholderBackground = o.inputPlaceholderBackground,
        text = o.text,
        label = o.label,
        placeholder = o.placeholder,
        separator = o.separator,
        dim = o.dim,
        dimmer = o.dimmer,
        // Themes without their own accentText use their primary, so it never leaks the default blue
        accentText = o.accentText ?: o.primary,
    )
}

// Android branch of `createColors` in apps/mobile/src/theme/themes.ts (it imports react-native, so it's ported by hand)
val LightBaseColors = BetterRailColors(
    isDark = false,
    hasOwnColors = false,
    background = Color(0xFFF2F2F7),
    secondaryBackground = Color(0xFFFFFFFF),
    tertiaryBackground = Color(0xFFF2F2F7),
    modalBackground = Color(0xFFF2F2F7),
    primary = Color(0xFF2196F3),
    accentText = Color(0xFF2196F3),
    primaryLighter = Color(0xFF47A0FF),
    primaryDarker = Color(0xFF0063CC),
    secondary = Color(0xFFFA827E),
    secondaryLighter = Color(0xFFF6EAE3),
    inputBackground = Color(0xFFFFFFFF),
    text = Color(0xFF111111),
    label = Color(0xFF757575),
    placeholder = Color(0xFFAFB4BD),
    whiteText = Color(0xFFFFFFFF),
    inputPlaceholderBackground = Color(0xFFE0E1E6),
    disabled = Color(0xFFAEAEB2),
    link = Color(0xFF2196F3),
    separator = Color(0xFFBDBDC2),
    success = Color(0xFF4DAF50),
    destroy = Color(0xFFFF5252),
    dim = Color(0xFF939AA4),
    dimmer = Color(0xFFE0E1E6),
    error = Color(0xFFDD3333),
    yellow = Color(0xFFF1C40F),
    grey = Color(0xFF8F8D93),
    greenText = Color(0xFF219F07),
    greenBackground = Color(0xFFE4FFDD),
    contrastedGreenBackground = Color(0xFFC7EEBE),
    stop = Color(0xFFFF5252),
    voucherText = Color(0xFFA35C00),
    voucherBackground = Color(0xFFFFF1D6),
    voucherBorder = Color(0xFFFBA928),
)

val DarkBaseColors = BetterRailColors(
    isDark = true,
    hasOwnColors = false,
    background = Color(0xFF1C1C1E),
    secondaryBackground = Color(0xFF000000),
    tertiaryBackground = Color(0xFF1C1C1E),
    modalBackground = Color(0xFF1C1C1E),
    primary = Color(0xFF0C83FF),
    accentText = Color(0xFF0C83FF),
    primaryLighter = Color(0xFF47A0FF),
    primaryDarker = Color(0xFF0063CC),
    secondary = Color(0xFF6F68DF),
    secondaryLighter = Color(0xFF464552),
    inputBackground = Color(0xFF2C2C2E),
    text = Color(0xFFFFFFFF),
    label = Color(0xFF98989F),
    placeholder = Color(0xFFAFB4BD),
    whiteText = Color(0xFFFFFFFF),
    inputPlaceholderBackground = Color(0xFF3A3A3C),
    disabled = Color(0xFF48484A),
    link = Color(0xFF0C83FF),
    separator = Color(0xFF3E3E41),
    success = Color(0xFF4DAF50),
    destroy = Color(0xFFFF5252),
    dim = Color(0xFF939AA4),
    dimmer = Color(0xFF3A3A3C),
    error = Color(0xFFDD3333),
    yellow = Color(0xFFF1C40F),
    grey = Color(0xFFE0E1E6),
    greenText = Color(0xFF8FDC7B),
    greenBackground = Color(0xFF475A42),
    contrastedGreenBackground = Color(0xFF5D7557),
    stop = Color(0xFFFF5252),
    voucherText = Color(0xFFFFC45C),
    voucherBackground = Color(0xFF3D3020),
    voucherBorder = Color(0xFF8A6526),
)

/** Route timeline colors from `use-route-colors.tsx` and `use-ride-progress-animation.tsx`. */
object RouteLineColors {
    fun idleLine(dark: Boolean) = if (dark) Color(0x99545458) else Color(0x4A3C3C43)
    fun idleCircle(dark: Boolean) = if (dark) Color(0xFF1C1C1E) else Color(0xFFF2F2F7)
    fun passedLine(dark: Boolean) = if (dark) Color(0xFF475A42) else Color(0xFF5CAB61)
    fun passedCircle(dark: Boolean) = if (dark) Color(0xFF698661) else Color(0xFFB0E1A5)
    fun inProgressLine(dark: Boolean) = if (dark) Color(0xFFE08A00) else Color(0xFFFF9500)
    val inProgressCircle = Color(0xFFF5AF00)
    /** The in-progress stop's flash: from its base color to the target and back, every 2 s */
    fun flash(dark: Boolean) = if (dark) Color(0xFFA36500) to Color(0xFFB87100) else Color(0xFFFDB035) to Color(0xFFFED89A)
}
