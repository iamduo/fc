package studio.filmcomputer.android.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/**
 * Film Computer v3 ("Optical Instrument") calibrated workspace modes.
 * Photo surround (`well`) stays neutral darkroom in both modes so prints and
 * negatives are always judged accurately.
 */
enum class OpticalThemeMode(val label: String, val shortLabel: String) {
    DARKROOM("DARKROOM", "DARK"),
    LIGHT_TABLE("LIGHT TABLE", "D50"),
}

@Immutable
data class OpticalPalette(
    val mode: OpticalThemeMode,
    val bg: Color,
    val rail: Color,
    val surface: Color,
    val elev: Color,
    val well: Color,
    val ink: Color,
    val ink2: Color,
    val ink3: Color,
    val line: Color,
    val lineStrong: Color,
    val invBg: Color,
    val invInk: Color,
    val coral: Color,
    val glass: Color,
    val glassLine: Color,
    val danger: Color,
    val curveRed: Color,
    val curveGreen: Color,
    val curveBlue: Color,
    val curveAmber: Color,
    val curveMagenta: Color,
) {
    val isLight: Boolean get() = mode == OpticalThemeMode.LIGHT_TABLE
}

val DarkroomPalette = OpticalPalette(
    mode = OpticalThemeMode.DARKROOM,
    bg = Color(0xFF0A0A0C),
    rail = Color(0xFF0F0F12),
    surface = Color(0xFF141418),
    elev = Color(0xFF1B1B20),
    well = Color(0xFF09090B),
    ink = Color(0xFFF3F2EE),
    ink2 = Color(0xFF8C8C92),
    ink3 = Color(0xFF525259),
    line = Color(0x18FFFFFF),       // rgba(255,255,255,0.095)
    lineStrong = Color(0x36FFFFFF), // rgba(255,255,255,0.21)
    invBg = Color(0xFFF3F2EE),
    invInk = Color(0xFF0C0C0E),
    coral = Color(0xFFFF7852),
    glass = Color(0xD1101014),      // rgba(16,16,20,0.82)
    glassLine = Color(0x26FFFFFF),
    danger = Color(0xFFE05246),
    curveRed = Color(0xFFFF8660),
    curveGreen = Color(0xFF74E7BF),
    curveBlue = Color(0xFF5EBDFF),
    curveAmber = Color(0xFFFFCF7A),
    curveMagenta = Color(0xFFE076D2),
)

val LightTablePalette = OpticalPalette(
    mode = OpticalThemeMode.LIGHT_TABLE,
    bg = Color(0xFFF0EEE8),         // Warm D50 archival baryta paper
    rail = Color(0xFFF5F3EE),
    surface = Color(0xFFEBE8E0),
    elev = Color(0xFFE3E0D7),
    well = Color(0xFF0B0B0D),       // Photo surround stays calibrated neutral darkroom!
    ink = Color(0xFF151517),
    ink2 = Color(0xFF61605B),
    ink3 = Color(0xFF999790),
    line = Color(0x1C151517),       // rgba(21,21,23,0.11)
    lineStrong = Color(0x40151517), // rgba(21,21,23,0.25)
    invBg = Color(0xFF151517),
    invInk = Color(0xFFF5F3EE),
    coral = Color(0xFFE8623C),
    glass = Color(0xD6121216),      // Smoked glass dock remains crisp over the darkroom well
    glassLine = Color(0x29FFFFFF),
    danger = Color(0xFFC93B30),
    curveRed = Color(0xFFD64E34),
    curveGreen = Color(0xFF20986C),
    curveBlue = Color(0xFF2672D2),
    curveAmber = Color(0xFFC48625),
    curveMagenta = Color(0xFFA8499C),
)

val LocalOpticalPalette = compositionLocalOf { DarkroomPalette }
val LocalOpticalModeToggle = compositionLocalOf<() -> Unit> { {} }

/**
 * Calibrated Darkroom neutral defaults retained for any static references
 * (such as camera viewfinder overlays and tests). Mode-aware UI should prefer
 * `LocalOpticalPalette.current`.
 */
object FcColors {
    val Stage = DarkroomPalette.bg
    val Surround = DarkroomPalette.well
    val StagePure = Color(0xFF000000)
    val Rail = DarkroomPalette.rail
    val Panel = DarkroomPalette.surface
    val PanelElevated = DarkroomPalette.elev
    val Marker = DarkroomPalette.coral
    val Silver = DarkroomPalette.ink2
    val SilverDim = DarkroomPalette.ink3
    val Rule = DarkroomPalette.line
    val RuleStrong = DarkroomPalette.lineStrong
    val Ink = DarkroomPalette.ink
    val Danger = DarkroomPalette.danger
    val CurveRed = DarkroomPalette.curveRed
    val CurveGreen = DarkroomPalette.curveGreen
    val CurveBlue = DarkroomPalette.curveBlue
    val CurveAmber = DarkroomPalette.curveAmber
    val CurveMagenta = DarkroomPalette.curveMagenta
}

private fun materialSchemeFor(p: OpticalPalette) = if (p.isLight) {
    lightColorScheme(
        primary = p.coral,
        onPrimary = Color(0xFF0A0A0C),
        secondary = p.ink2,
        onSecondary = p.invInk,
        background = p.bg,
        onBackground = p.ink,
        surface = p.rail,
        onSurface = p.ink,
        surfaceVariant = p.surface,
        onSurfaceVariant = p.ink2,
        outline = p.lineStrong,
        outlineVariant = p.line,
        error = p.danger,
        onError = Color.White,
    )
} else {
    darkColorScheme(
        primary = p.coral,
        onPrimary = Color(0xFF0A0A0C),
        secondary = p.ink2,
        onSecondary = p.invInk,
        background = p.bg,
        onBackground = p.ink,
        surface = p.rail,
        onSurface = p.ink,
        surfaceVariant = p.surface,
        onSurfaceVariant = p.ink2,
        outline = p.lineStrong,
        outlineVariant = p.line,
        error = p.danger,
        onError = Color.White,
    )
}

private fun typographyFor(p: OpticalPalette) = Typography(
    titleLarge = TextStyle(fontSize = 22.sp, fontWeight = FontWeight.Normal, letterSpacing = (-0.5).sp, color = p.ink),
    titleMedium = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.Medium, letterSpacing = (-0.25).sp, color = p.ink),
    bodyMedium = TextStyle(fontSize = 14.sp, color = p.ink),
    bodySmall = TextStyle(fontSize = 12.sp, color = p.ink2),
    labelMedium = TextStyle(fontSize = 11.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace, letterSpacing = 0.6.sp, color = p.ink),
    labelSmall = TextStyle(fontSize = 9.5.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace, letterSpacing = 1.0.sp, color = p.ink2),
)

@Composable
fun FilmComputerTheme(
    mode: OpticalThemeMode? = null,
    onToggleMode: (() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    var internalMode by rememberSaveable { mutableStateOf(OpticalThemeMode.DARKROOM) }
    val resolvedMode = mode ?: internalMode
    val toggle: () -> Unit = onToggleMode ?: {
        internalMode = if (internalMode == OpticalThemeMode.DARKROOM) {
            OpticalThemeMode.LIGHT_TABLE
        } else {
            OpticalThemeMode.DARKROOM
        }
    }
    val palette = if (resolvedMode == OpticalThemeMode.LIGHT_TABLE) LightTablePalette else DarkroomPalette

    CompositionLocalProvider(
        LocalOpticalPalette provides palette,
        LocalOpticalModeToggle provides toggle,
    ) {
        MaterialTheme(
            colorScheme = materialSchemeFor(palette),
            typography = typographyFor(palette),
            content = content,
        )
    }
}
