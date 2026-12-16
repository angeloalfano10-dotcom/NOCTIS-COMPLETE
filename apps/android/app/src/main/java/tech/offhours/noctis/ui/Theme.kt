@file:OptIn(ExperimentalTextApi::class)

package tech.offhours.noctis.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import tech.offhours.noctis.R

/** The colours. One accent (amber), text with the contrast Google asks for, and a page that follows the phone's Light or Dark.
 *  The night window (a dark sky) stays dark in both. */
@Immutable
class Palette(
    val dark: Boolean,
    val page: Color,
    val card: Color,
    val primary: Color,
    val secondary: Color,
    val tertiary: Color,
    val accent: Color,
    val onAccent: Color,
    val hair: Color,
    val fill: Color,
    val error: Color,
    val ok: Color,
)

// The same colours as the iPhone app: the grouped grey page of Settings and Health, white cards on it (one step above the page in
// Dark), and NOCTIS's one amber accent. Second-line grey is deeper than the system's, so small words stay readable (5.7 to 1).
val LightPalette = Palette(
    dark = false, page = Color(0xFFF2F2F7), card = Color(0xFFFFFFFF), primary = Color(0xFF000000), secondary = Color(0xFF66666C),
    tertiary = Color(0xFF7C7C84), accent = Color(0xFFB34A00), onAccent = Color(0xFFFFFFFF), hair = Color(0x4A3C3C43),
    fill = Color(0x1F767680), error = Color(0xFFC4261D), ok = Color(0xFF248A3D))

val DarkPalette = Palette(
    dark = true, page = Color(0xFF000000), card = Color(0xFF1C1C1E), primary = Color(0xFFFFFFFF), secondary = Color(0xFF9D9DA5),
    tertiary = Color(0xFF7F7F87), accent = Color(0xFFFFB36B), onAccent = Color(0xFF1B1005), hair = Color(0x99545458),
    fill = Color(0x3D767680), error = Color(0xFFFF7A6E), ok = Color(0xFF30D158))

val LocalPalette = staticCompositionLocalOf { DarkPalette }

/** The palette of the screen being drawn. */
val P: Palette @Composable @ReadOnlyComposable get() = LocalPalette.current

/** Always-dark colours, for the night window, the welcome screen and the night itself. */
object Night {
    val Top = Color(0xFF0B0F24)
    val Mid = Color(0xFF17163A)
    val Bottom = Color(0xFF241A3F)
    val Text = Color(0xFFF5F2EC)
    val Muted = Color(0xFFB9B3C9)
    val Lamp = Color(0xFFFFB36B)
    val Dawn = Color(0xFFFFD2A2)
    val Black = Color(0xFF0B0A0C)
}

@OptIn(ExperimentalTextApi::class)
private fun manrope(w: Int, weight: FontWeight) =
    Font(R.font.manrope, weight = weight, variationSettings = FontVariation.Settings(FontVariation.weight(w)))

/** Manrope, only for the "offhours" wordmark. */
val Manrope = FontFamily(manrope(700, FontWeight.Bold), manrope(800, FontWeight.ExtraBold))

@OptIn(ExperimentalTextApi::class)
private fun inter(w: Int, opsz: Float) =
    Font(R.font.inter, weight = FontWeight(w), variationSettings = FontVariation.Settings(FontVariation.weight(w), FontVariation.Setting("opsz", opsz)))

/** Inter, the open font closest to the iPhone's San Francisco: its text cut for reading sizes, its display cut for titles. */
val InterText = FontFamily(inter(400, 16f), inter(500, 16f), inter(600, 16f), inter(700, 16f))
val InterDisplay = FontFamily(inter(400, 32f), inter(500, 32f), inter(600, 32f), inter(700, 32f))

@OptIn(ExperimentalTextApi::class)
private fun nunito(w: Int) = Font(R.font.nunito, weight = FontWeight(w), variationSettings = FontVariation.Settings(FontVariation.weight(w)))

/** Nunito, a rounded face like SF Rounded: only for the greeting, the big numbers and the code, which echo the round eyes. */
val Rounded = FontFamily(nunito(600), nunito(700), nunito(800))

/** Inter's own tracking curve, so text sits as tight as San Francisco does at each size. */
private fun track(size: Float) = (-0.0223f + 0.185f * kotlin.math.exp(-0.1745f * size)).em

private fun text(size: Float, line: Float, weight: Int, family: FontFamily = if (size >= 22f) InterDisplay else InterText, tnum: Boolean = false) =
    TextStyle(fontFamily = family, fontWeight = FontWeight(weight), fontSize = size.sp, lineHeight = line.sp, letterSpacing = track(size),
        fontFeatureSettings = if (tnum) "tnum" else null,
        lineHeightStyle = androidx.compose.ui.text.style.LineHeightStyle(androidx.compose.ui.text.style.LineHeightStyle.Alignment.Center,
            androidx.compose.ui.text.style.LineHeightStyle.Trim.None))

/** Text roles: the iPhone app's type scale (largeTitle 34, title 28, title2 22, title3 20, headline 17, body 17, subheadline 15,
 *  footnote 13), in sp so they follow the phone's font size. Regular to Bold only: thin weights are hard to read at night. */
object T {
    val Display = text(34f, 41f, 700, Rounded).copy(letterSpacing = (-0.01).em)
    val LargeTitle = text(34f, 41f, 700)
    val Hero = text(28f, 34f, 800, Rounded).copy(letterSpacing = (-0.005).em)
    val Big = text(34f, 41f, 700, Rounded, tnum = true).copy(letterSpacing = (-0.01).em)
    val Code = text(28f, 34f, 800, Rounded, tnum = true)
    val Title = text(22f, 28f, 700, tnum = true)
    val Section = text(20f, 25f, 600)
    val Headline = text(17f, 22f, 600, tnum = true)
    val Body = text(17f, 22f, 400)
    val Label = text(17f, 22f, 400)
    val Small = text(15f, 20f, 400, tnum = true)
    val Eyebrow = text(15f, 20f, 600)
    val Footnote = text(13f, 18f, 400)
    val Caption = text(11f, 13f, 600)
    val Button = text(17f, 22f, 600)
    val Mark = TextStyle(fontFamily = Manrope, fontWeight = FontWeight.Bold, fontSize = 19.sp, letterSpacing = (-0.035).em)
}

@Composable
fun NoctisTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val p = if (dark) DarkPalette else LightPalette
    val scheme = if (dark) darkColorScheme(
        primary = p.accent, onPrimary = p.onAccent, background = p.page, onBackground = p.primary, surface = p.card, onSurface = p.primary,
        surfaceVariant = p.fill, onSurfaceVariant = p.secondary, error = p.error, outline = p.hair, secondaryContainer = p.fill,
        onSecondaryContainer = p.primary, surfaceContainer = p.card, surfaceContainerHigh = p.card, surfaceContainerHighest = p.fill,
        surfaceContainerLow = p.page, surfaceContainerLowest = p.page, surfaceTint = Color.Transparent)
    else lightColorScheme(
        primary = p.accent, onPrimary = p.onAccent, background = p.page, onBackground = p.primary, surface = p.card, onSurface = p.primary,
        surfaceVariant = p.fill, onSurfaceVariant = p.secondary, error = p.error, outline = p.hair, secondaryContainer = p.fill,
        onSecondaryContainer = p.primary, surfaceContainer = p.card, surfaceContainerHigh = p.card, surfaceContainerHighest = p.fill,
        surfaceContainerLow = p.page, surfaceContainerLowest = p.page, surfaceTint = Color.Transparent)
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(colorScheme = scheme, typography = Typography(bodyLarge = T.Body, bodyMedium = T.Small, labelLarge = T.Button, titleLarge = T.Title), content = content)
    }
}
