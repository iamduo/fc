package studio.filmcomputer.android.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object FcColors {
    val Stage = Color(0xFF101010)         // Matches Color.surround = Color(white: 0.062)
    val Surround = Color(0xFF101010)
    val StagePure = Color(0xFF000000)     // Pure black for Camera viewfinder & LightTable matte
    val Panel = Color(0xFF171717)         // Matches ToolPanel Color(white: 0.09)
    val PanelElevated = Color(0xFF1E1E20)
    val Marker = Color(0xFFFF815D)        // Warm ray of the Film Computer mark (@color/fc_marker)
    val Silver = Color(0xFFC2C2C2)        // Exact Color(white: 0.76)
    val SilverDim = Color(0xFF828287)
    val Rule = Color(0x36FFFFFF)          // Exact Color.white.opacity(0.21)
    val RuleStrong = Color(0x5CFFFFFF)
    val Ink = Color(0xFFFFFFFF)
    val Danger = Color(0xFFE05246)
    val CurveRed = Color(0xFFE85D54)
    val CurveGreen = Color(0xFF63C77C)
    val CurveBlue = Color(0xFF5A9CF5)
    val CurveAmber = Color(0xFFFFC98A)
}

private val DarkColors = darkColorScheme(
    primary = FcColors.Marker,
    onPrimary = Color.Black,
    secondary = FcColors.Silver,
    onSecondary = Color.Black,
    background = FcColors.Stage,
    onBackground = FcColors.Ink,
    surface = FcColors.Panel,
    onSurface = FcColors.Ink,
    surfaceVariant = FcColors.PanelElevated,
    onSurfaceVariant = FcColors.Silver,
    outline = FcColors.Rule,
    error = FcColors.Danger,
)

private val DarkTypography = Typography(
    titleLarge = TextStyle(fontSize = 21.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.45).sp, color = FcColors.Ink),
    titleMedium = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.25).sp, color = FcColors.Ink),
    bodyMedium = TextStyle(fontSize = 14.sp, color = FcColors.Ink),
    bodySmall = TextStyle(fontSize = 12.sp, color = FcColors.Silver),
    labelMedium = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace, letterSpacing = 0.4.sp),
    labelSmall = TextStyle(fontSize = 10.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Monospace, letterSpacing = 0.8.sp),
)

@Composable
fun FilmComputerTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = DarkColors,
        typography = DarkTypography,
        content = content,
    )
}
