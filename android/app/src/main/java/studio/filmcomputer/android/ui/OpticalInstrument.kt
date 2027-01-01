package studio.filmcomputer.android.ui

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.BWContrastFilter
import studio.filmcomputer.android.core.FilmOptions
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.ScanFinish
import studio.filmcomputer.android.core.ScanMath
import studio.filmcomputer.android.core.ScanScopes
import studio.filmcomputer.android.core.Stock
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Film Computer v3 ("Optical Instrument") reusable darkroom instrument components.
 */

@Composable
fun OpticalModeToggleButton(
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val toggle = LocalOpticalModeToggle.current
    val haptic = LocalHapticFeedback.current
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(6.dp))
            .clickable(role = Role.Button) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                toggle()
            }
            .padding(horizontal = if (compact) 6.dp else 8.dp, vertical = 5.dp)
            .semantics {
                contentDescription = "Switch between Darkroom and Light Table mode"
                stateDescription = palette.mode.label
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Canvas(modifier = Modifier.size(10.dp)) {
            val r = size.minDimension * 0.5f
            val c = Offset(size.width * 0.5f, size.height * 0.5f)
            val clipCircle = Path().apply {
                addOval(androidx.compose.ui.geometry.Rect(c.x - r, c.y - r, c.x + r, c.y + r))
            }
            clipPath(clipCircle) {
                drawRect(Color(0xFFF0EEE8))
                val darkHalf = Path().apply {
                    moveTo(size.width, 0f)
                    lineTo(size.width, size.height)
                    lineTo(0f, size.height)
                    close()
                }
                drawPath(darkHalf, Color(0xFF0A0A0C))
            }
            drawCircle(
                color = palette.lineStrong,
                radius = r - 0.5f,
                center = c,
                style = Stroke(width = 1.dp.toPx()),
            )
        }
        Text(
            text = if (compact) palette.mode.shortLabel else palette.mode.label,
            fontSize = 9.5.sp,
            fontWeight = FontWeight.Medium,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 1.0.sp,
            color = palette.ink2,
            maxLines = 1,
        )
    }
}

/** Monospaced architectural Swiss hairline section header (`01 / FILM EXPOSURE` … `−1.5 … +1.5 EV`). */
@Composable
fun OpticalSectionHeader(
    index: String,
    title: String,
    trailing: String? = null,
    trailingAccent: Boolean = false,
    onTrailingClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = buildAnnotatedString {
                if (index.isNotEmpty()) {
                    val numbered = index.length == 2 && index.all { it.isDigit() }
                    withStyle(SpanStyle(color = if (numbered) palette.signal else palette.ink2)) { append(index) }
                    append(" / ")
                }
                append(title.uppercase())
            },
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 0.9.sp,
            lineHeight = 14.sp,
            color = if (index.isEmpty()) palette.ink2 else palette.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false).semantics { heading() },
        )
        if (trailing != null) {
            Spacer(Modifier.width(8.dp))
            Text(
                text = trailing.uppercase(),
                fontSize = if (onTrailingClick != null) 10.sp else 9.5.sp,
                fontWeight = if (onTrailingClick != null) FontWeight.SemiBold else FontWeight.Medium,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.8.sp,
                color = if (trailingAccent) palette.signal else palette.ink2,
                maxLines = 1,
                modifier = if (onTrailingClick != null) {
                    Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .clickable(role = Role.Button, onClick = onTrailingClick)
                        .padding(vertical = 12.dp)
                } else {
                    Modifier
                },
            )
        }
    }
}

/** Secondary rail actions keep a full touch target without adding a button well. */
@Composable
internal fun OpticalRailAction(label: String, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .sizeIn(minWidth = 48.dp, minHeight = 48.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            lineHeight = 16.sp,
            letterSpacing = 0.sp,
            color = LocalOpticalPalette.current.ink2,
        )
    }
}

sealed interface ReticleMode {
    data class Sensitometer(
        val value: Double,
        val minVal: Double = -1.5,
        val maxVal: Double = 1.5,
        val isSlide: Boolean = false,
    ) : ReticleMode

    data class ColorHead(
        val warmth: Double,
        val tint: Double,
        val maxWarmth: Double = 0.60,
        val maxTint: Double = 0.45,
        val onPreview: ((Double, Double) -> Unit)? = null,
        val onCommit: ((Double, Double) -> Unit)? = null,
    ) : ReticleMode

    data class ToneLoupe(
        val finish: ScanFinish,
        val scopes: ScanScopes?,
    ) : ReticleMode

    data class HorizonLevel(
        val angleDeg: Double,
        val maxDeg: Double = 15.0,
    ) : ReticleMode
}

/**
 * Circular darkroom photometer / sensitometer reticle.
 * Renders a 48-tick outer lens-barrel graduation ring, Rebate Gold outer index chevron,
 * machined dark anodized bezel (with crisp double machined rim in Light Table mode),
 * and an inner glass aperture for H&D / E-6 reversal curve, interactive 2D Color Head,
 * live Tone Loupe, or Horizon Level.
 */
@Composable
fun OpticalReticle(
    mode: ReticleMode,
    size: Dp = 128.dp,
    modifier: Modifier = Modifier,
    showScale: Boolean = true,
) {
    val palette = LocalOpticalPalette.current
    val density = LocalDensity.current
    val textMeasurer = rememberTextMeasurer()
    val haptic = LocalHapticFeedback.current
    val latestMode by rememberUpdatedState(mode)

    // Pre-measure static reticle captions & compass letters so continuous drags
    // never rerun HarfBuzz/StaticLayout text shaping on every frame.
    val sidePx = with(density) { size.toPx() }
    val captionFontSp = with(density) { max(sidePx * 0.056f, 6.5.sp.toPx()).toSp() }
    val horizonFontSp = with(density) { max(sidePx * 0.052f, 6.sp.toPx()).toSp() }
    val compassFontSp = with(density) { max(sidePx * 0.068f, 7.sp.toPx()).toSp() }

    val sensitometerSlide = (mode as? ReticleMode.Sensitometer)?.isSlide == true
    val sensCaption = remember(size, density.density, sensitometerSlide) {
        textMeasurer.measure(
            text = if (sensitometerSlide) "E-6 D-LOG H" else "H&D CURVE",
            style = TextStyle(
                fontSize = captionFontSp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.52f),
            ),
        )
    }
    val compassLayouts = remember(size, density.density) {
        val compassStyle = TextStyle(
            fontSize = compassFontSp,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.SemiBold,
        )
        listOf(
            textMeasurer.measure("C", compassStyle.copy(color = Color(0xCC5EBDFF))),
            textMeasurer.measure("W", compassStyle.copy(color = Color(0xD2FFCF7A))),
            textMeasurer.measure("G", compassStyle.copy(color = Color(0xCC74E7BF))),
            textMeasurer.measure("M", compassStyle.copy(color = Color(0xCCDC7ED6))),
        )
    }
    val toneCaption = remember(size, density.density) {
        textMeasurer.measure(
            text = "TONE LOUPE",
            style = TextStyle(
                fontSize = captionFontSp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.52f),
            ),
        )
    }
    val horizonCaption = remember(size, density.density) {
        textMeasurer.measure(
            text = "HORIZON LEVEL",
            style = TextStyle(
                fontSize = horizonFontSp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = Color.White.copy(alpha = 0.50f),
            ),
        )
    }

    val interactiveModifier = if (mode is ReticleMode.ColorHead && (mode.onPreview != null || mode.onCommit != null)) {
        Modifier
            .pointerInput(Unit) {
                detectTapGestures { pt ->
                    val ch = latestMode as? ReticleMode.ColorHead ?: return@detectTapGestures
                    val cx = this.size.width * 0.5f
                    val cy = this.size.height * 0.5f
                    val spanR = (min(this.size.width, this.size.height) * 0.35f * 0.66f).coerceAtLeast(1f)
                    val w = (((pt.x - cx) / spanR) * ch.maxWarmth).coerceIn(-ch.maxWarmth, ch.maxWarmth)
                    val t = (((cy - pt.y) / spanR) * ch.maxTint).coerceIn(-ch.maxTint, ch.maxTint)
                    val rw = (w * 100.0).roundToInt() / 100.0
                    val rt = (t * 100.0).roundToInt() / 100.0
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    ch.onCommit?.invoke(rw, rt) ?: ch.onPreview?.invoke(rw, rt)
                }
            }
            .pointerInput(Unit) {
                var lastW = 0.0
                var lastT = 0.0
                detectDragGestures(
                    onDragStart = { pt ->
                        val ch = latestMode as? ReticleMode.ColorHead ?: return@detectDragGestures
                        val cx = this.size.width * 0.5f
                        val cy = this.size.height * 0.5f
                        val spanR = (min(this.size.width, this.size.height) * 0.35f * 0.66f).coerceAtLeast(1f)
                        lastW = ((((pt.x - cx) / spanR) * ch.maxWarmth).coerceIn(-ch.maxWarmth, ch.maxWarmth) * 100.0).roundToInt() / 100.0
                        lastT = ((((cy - pt.y) / spanR) * ch.maxTint).coerceIn(-ch.maxTint, ch.maxTint) * 100.0).roundToInt() / 100.0
                        ch.onPreview?.invoke(lastW, lastT)
                    },
                    onDrag = { change, _ ->
                        change.consume()
                        val ch = latestMode as? ReticleMode.ColorHead ?: return@detectDragGestures
                        val cx = this.size.width * 0.5f
                        val cy = this.size.height * 0.5f
                        val spanR = (min(this.size.width, this.size.height) * 0.35f * 0.66f).coerceAtLeast(1f)
                        lastW = ((((change.position.x - cx) / spanR) * ch.maxWarmth).coerceIn(-ch.maxWarmth, ch.maxWarmth) * 100.0).roundToInt() / 100.0
                        lastT = ((((cy - change.position.y) / spanR) * ch.maxTint).coerceIn(-ch.maxTint, ch.maxTint) * 100.0).roundToInt() / 100.0
                        ch.onPreview?.invoke(lastW, lastT)
                    },
                    onDragEnd = {
                        val ch = latestMode as? ReticleMode.ColorHead ?: return@detectDragGestures
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        ch.onCommit?.invoke(lastW, lastT)
                    },
                    onDragCancel = {
                        val ch = latestMode as? ReticleMode.ColorHead ?: return@detectDragGestures
                        ch.onCommit?.invoke(ch.warmth, ch.tint)
                    },
                )
            }
    } else {
        Modifier
    }

    Canvas(modifier = modifier.size(size).then(interactiveModifier)) {
        val side = this.size.minDimension
        val cx = this.size.width * 0.5f
        val cy = this.size.height * 0.5f
        val center = Offset(cx, cy)
        val housingR = side * 0.47f
        val signal = palette.wellSignal

        // Double machined rim in Light Table mode so the dark anodized reticle seats physically into baryta paper
        if (palette.isLight) {
            drawCircle(
                color = Color(0x29141418),
                radius = housingR + 1.5.dp.toPx(),
                center = center,
                style = Stroke(width = 1.4.dp.toPx()),
            )
        }

        // Dark anodized bezel body
        drawCircle(
            color = if (palette.isLight) Color(0xFF121215) else Color(0xFF070709),
            radius = housingR,
            center = center,
        )
        drawCircle(
            color = Color.White.copy(alpha = 0.14f),
            radius = housingR,
            center = center,
            style = Stroke(width = 1.dp.toPx()),
        )

        if (showScale) {
            // 48-tick outer lens-barrel graduation ring (-135° to +135°)
            val rOut = side * 0.44f
            for (i in 0..48) {
                val deg = -135.0 + (i / 48.0) * 270.0 - 90.0
                val rad = deg * PI / 180.0
                val major = i % 8 == 0
                val tickLen = if (major) side * 0.032f else side * 0.015f
                val ca = cos(rad).toFloat()
                val sa = sin(rad).toFloat()
                drawLine(
                    color = when {
                        i == 24 -> Color.White.copy(alpha = 0.82f)
                        major -> Color.White.copy(alpha = 0.42f)
                        else -> Color.White.copy(alpha = 0.15f)
                    },
                    start = Offset(cx + ca * rOut, cy + sa * rOut),
                    end = Offset(cx + ca * (rOut - tickLen), cy + sa * (rOut - tickLen)),
                    strokeWidth = if (major) 1.1.dp.toPx() else 0.7.dp.toPx(),
                )
            }

            // Normalized outer index chevron angle
            val normIndex = when (mode) {
                is ReticleMode.Sensitometer -> {
                    val span = (mode.maxVal - mode.minVal).coerceAtLeast(1e-5)
                    ((mode.value - mode.minVal) / span).coerceIn(0.0, 1.0)
                }
                is ReticleMode.ColorHead -> ((mode.warmth / mode.maxWarmth + 1.0) * 0.5).coerceIn(0.0, 1.0)
                is ReticleMode.ToneLoupe -> ((mode.finish.exposure + 2.0) / 4.0).coerceIn(0.0, 1.0)
                is ReticleMode.HorizonLevel -> ((mode.angleDeg / mode.maxDeg + 1.0) * 0.5).coerceIn(0.0, 1.0)
            }
            val chevronDeg = (-135.0 + normIndex * 270.0).toFloat()
            rotate(degrees = chevronDeg, pivot = center) {
                val chevHalf = side * 0.017f
                val chevDepth = side * 0.042f
                val p = Path().apply {
                    moveTo(cx - chevHalf, cy - rOut)
                    lineTo(cx + chevHalf, cy - rOut)
                    lineTo(cx, cy - rOut + chevDepth)
                    close()
                }
                drawPath(p, color = signal)
            }
        }

        // Inner circular glass aperture
        val innerR = side * 0.35f
        drawCircle(
            color = Color.White.copy(alpha = 0.13f),
            radius = innerR,
            center = center,
            style = Stroke(width = 0.8.dp.toPx()),
        )

        val innerClip = Path().apply {
            addOval(androidx.compose.ui.geometry.Rect(cx - innerR, cy - innerR, cx + innerR, cy + innerR))
        }

        clipPath(innerClip) {
            when (mode) {
                is ReticleMode.Sensitometer -> {
                    val x0 = cx - innerR * 0.78f
                    val x1 = cx + innerR * 0.78f
                    val y0 = cy + innerR * 0.50f
                    val y1 = cy - innerR * 0.62f
                    // An illustrative density response, independent of the stock calibration.
                    fun densityAt(x: Double): Float {
                        val density = (1.0 / (1.0 + exp(-7.0 * (x - 0.5)))).toFloat()
                        return if (mode.isSlide) 1f - density else density
                    }
                    for (i in 1..3) {
                        val x = x0 + (x1 - x0) * i / 4f
                        val y = y0 + (y1 - y0) * i / 4f
                        drawLine(Color.White.copy(0.08f), Offset(x, y0), Offset(x, y1), 0.75.dp.toPx())
                        drawLine(Color.White.copy(0.08f), Offset(x0, y), Offset(x1, y), 0.75.dp.toPx())
                    }
                    val path = Path()
                    for (i in 0..64) {
                        val t = i / 64.0
                        val px = x0 + (t * (x1 - x0)).toFloat()
                        val py = y0 - densityAt(t) * (y0 - y1)
                        if (i == 0) path.moveTo(px, py) else path.lineTo(px, py)
                    }
                    drawPath(path, color = Color.White.copy(0.88f), style = Stroke(width = 1.5.dp.toPx()))
                    val span = (mode.maxVal - mode.minVal).coerceAtLeast(1e-5)
                    val u = ((mode.value - mode.minVal) / span).coerceIn(0.0, 1.0)
                    val d = densityAt(u)
                    val mx = x0 + (u * (x1 - x0)).toFloat()
                    val my = y0 - d * (y0 - y1)

                    drawLine(
                        color = signal.copy(alpha = 0.48f),
                        start = Offset(mx, cy - innerR),
                        end = Offset(mx, cy + innerR),
                        strokeWidth = 0.9.dp.toPx(),
                    )
                    drawCircle(color = signal, radius = 4.dp.toPx(), center = Offset(mx, my))
                    drawCircle(
                        color = palette.well,
                        radius = 4.5.dp.toPx(),
                        center = Offset(mx, my),
                        style = Stroke(width = 1.dp.toPx()),
                    )

                    drawText(
                        textLayoutResult = sensCaption,
                        topLeft = Offset(cx - sensCaption.size.width / 2f, cy + innerR - sensCaption.size.height - side * 0.045f),
                    )
                }

                is ReticleMode.ColorHead -> {
                    // Concentric calibration rings & axes
                    for (f in listOf(0.36f, 0.70f)) {
                        drawCircle(
                            color = Color.White.copy(alpha = 0.12f),
                            radius = innerR * f,
                            center = center,
                            style = Stroke(width = 0.8.dp.toPx()),
                        )
                    }
                    drawLine(Color.White.copy(0.10f), Offset(cx - innerR, cy), Offset(cx + innerR, cy), 0.7.dp.toPx())
                    drawLine(Color.White.copy(0.10f), Offset(cx, cy - innerR), Offset(cx, cy + innerR), 0.7.dp.toPx())

                    val cLayout = compassLayouts[0]
                    val wLayout = compassLayouts[1]
                    val gLayout = compassLayouts[2]
                    val mLayout = compassLayouts[3]
                    val inset = innerR * 0.76f
                    drawText(cLayout, topLeft = Offset(cx - inset - cLayout.size.width * 0.5f, cy - cLayout.size.height * 0.5f))
                    drawText(wLayout, topLeft = Offset(cx + inset - wLayout.size.width * 0.5f, cy - wLayout.size.height * 0.5f))
                    drawText(gLayout, topLeft = Offset(cx - gLayout.size.width * 0.5f, cy - inset - gLayout.size.height * 0.5f))
                    drawText(mLayout, topLeft = Offset(cx - mLayout.size.width * 0.5f, cy + inset - mLayout.size.height * 0.5f))

                    val bx = cx + ((mode.warmth / mode.maxWarmth).coerceIn(-1.0, 1.0) * (innerR * 0.66)).toFloat()
                    val by = cy - ((mode.tint / mode.maxTint).coerceIn(-1.0, 1.0) * (innerR * 0.66)).toFloat()
                    drawLine(Color.White.copy(alpha = 0.45f), center, Offset(bx, by), 1.dp.toPx())
                    drawCircle(color = signal, radius = 3.5.dp.toPx(), center = Offset(bx, by))
                    drawCircle(Color.White, radius = 6.5.dp.toPx(), center = Offset(bx, by), style = Stroke(1.1.dp.toPx()))
                }

                is ReticleMode.ToneLoupe -> {
                    val x0 = cx - innerR * 0.78f
                    val x1 = cx + innerR * 0.78f
                    val y0 = cy + innerR * 0.44f
                    val y1 = cy - innerR * 0.58f
                    val spanX = x1 - x0
                    val spanY = y0 - y1

                    val scopes = mode.scopes
                    if (scopes != null && scopes.histR.isNotEmpty()) {
                        listOf(
                            scopes.histB to Color(0x285EBDFF),
                            scopes.histG to Color(0x2874E7BF),
                            scopes.histR to Color(0x2EFF8A66),
                        ).forEach { (arr, fillCol) ->
                            val path = Path().apply {
                                moveTo(x0, y0)
                                arr.forEachIndexed { idx, v ->
                                    val t = idx.toFloat() / (arr.lastIndex.coerceAtLeast(1))
                                    lineTo(x0 + t * spanX, y0 - v.coerceIn(0f, 1f) * spanY * 0.86f)
                                }
                                lineTo(x1, y0)
                                close()
                            }
                            drawPath(path, color = fillCol)
                        }
                    } else {
                        // Graceful neutral spectral histogram envelope while preview renders
                        listOf(
                            0.28f to Color(0x265EBDFF),
                            0.50f to Color(0x2674E7BF),
                            0.70f to Color(0x2BFF8A66),
                        ).forEach { (off, fillCol) ->
                            val path = Path().apply {
                                moveTo(x0, y0)
                                for (i in 0..32) {
                                    val t = i / 32f
                                    val v = (0.16 + 0.62 * exp(-((t - off) * 3.8).pow(2)) + 0.40 * exp(-((t - 0.15) * 6.2).pow(2)))
                                        .coerceIn(0.0, 1.0)
                                    lineTo(x0 + t * spanX, y0 - (v * spanY * 0.82).toFloat())
                                }
                                lineTo(x1, y0)
                                close()
                            }
                            drawPath(path, color = fillCol)
                        }
                    }

                    // Clean diagonal baseline chord
                    drawLine(Color.White.copy(alpha = 0.22f), Offset(x0, y0), Offset(x1, y1), 0.9.dp.toPx())

                    // Live tone transfer curve
                    val curve = Path()
                    for (i in 0..40) {
                        val t = i / 40.0
                        val y = ScanMath.evalToneCurve(t, mode.finish).coerceIn(0.0, 1.0)
                        val px = x0 + (t * spanX).toFloat()
                        val py = y0 - (y * spanY).toFloat()
                        if (i == 0) curve.moveTo(px, py) else curve.lineTo(px, py)
                    }
                    drawPath(curve, color = Color(0xFFF3F2EE), style = Stroke(width = 1.5.dp.toPx()))

                    drawText(
                        textLayoutResult = toneCaption,
                        topLeft = Offset(cx - toneCaption.size.width / 2f, cy + innerR - toneCaption.size.height - side * 0.055f),
                    )
                }

                is ReticleMode.HorizonLevel -> {
                    // Fixed reference horizon
                    drawLine(
                        color = Color.White.copy(alpha = 0.24f),
                        start = Offset(cx - innerR * 0.78f, cy),
                        end = Offset(cx + innerR * 0.78f, cy),
                        strokeWidth = 1.dp.toPx(),
                    )
                    // Tilting Rebate Gold horizon bar
                    rotate(degrees = mode.angleDeg.toFloat(), pivot = center) {
                        drawLine(
                            color = signal,
                            start = Offset(cx - innerR * 0.68f, cy),
                            end = Offset(cx + innerR * 0.68f, cy),
                            strokeWidth = 1.9.dp.toPx(),
                            cap = StrokeCap.Round,
                        )
                        drawCircle(color = signal, radius = 3.2.dp.toPx(), center = center)
                    }
                    drawText(
                        textLayoutResult = horizonCaption,
                        topLeft = Offset(cx - horizonCaption.size.width / 2f, cy + innerR - horizonCaption.size.height - side * 0.055f),
                    )
                }
            }
        }
    }
}

@Immutable
data class StockRebateMeta(
    val chemistry: String,
    val illuminant: String,
    val speed: String,
    val edgeColor: Color,
)

fun stockRebateMeta(stock: Stock?, palette: OpticalPalette = DarkroomPalette): StockRebateMeta {
    if (stock == null) return StockRebateMeta("C-41", "5500K", "400", palette.signal)
    val id = stock.id.lowercase()
    val name = stock.name.lowercase()
    val chemistry = when {
        id == "neutral" -> "RAW"
        id == "natural" -> "NAT"
        stock.isBW -> "B&W"
        id.contains("kodachrome") || name.contains("kodachrome") -> "K-14"
        stock.slide -> "E-6"
        stock.instant -> "INST"
        id.contains("vision3") || id.contains("5219") || id.contains("5207") || id.contains("250d") || id.contains("500t") -> "ECN-2"
        stock.paper -> "C-41"
        else -> "FILM"
    }
    val illuminant = when {
        id == "neutral" -> "sRGB"
        id == "natural" -> "D65"
        id == "ortho80" -> "ORTHO"
        stock.isBW -> "D50"
        stock.tungsten || id.contains("800t") || id.contains("500t") -> "3200K"
        stock.slide -> "D50"
        else -> "5500K"
    }
    val speedRegex = Regex("""(\d{2,4}[tTdD]?)""")
    val speed = when {
        id == "neutral" -> "LIN"
        id == "natural" -> "2D"
        id == "original" -> "ORIG"
        id == "doublex5222" -> "250"
        else -> speedRegex.find(stock.name)?.value?.uppercase()
            ?: speedRegex.find(stock.id)?.value?.uppercase()
            ?: if (stock.slide) "100" else if (stock.instant) "600" else "400"
    }
    val edgeColor = when {
        stock.isBW -> palette.ink2
        stock.tungsten || id.contains("800t") || id.contains("500t") -> palette.curveBlue
        stock.slide && (id.contains("velvia") || id.contains("provia")) -> palette.curveGreen
        stock.slide && id.contains("kodachrome") -> palette.curveAmber
        stock.slide -> palette.curveGreen
        stock.instant -> palette.curveMagenta
        id == "neutral" -> palette.ink2
        else -> palette.signal
    }
    return StockRebateMeta(chemistry, illuminant, speed, edgeColor)
}

/**
 * 35mm micro-sprocket archival film specimen card showing chemistry (`C-41 / E-6 / K-14`),
 * illuminant (`5500K / D50 / 3200K`), and crisp speed numeral (`400`, `800T`, `100`, `50`, `64`).
 */
@Composable
fun ArchivalRebateBadge(
    stock: Stock,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
    highlighted: Boolean = false,
) {
    val palette = LocalOpticalPalette.current
    val meta = remember(stock.id, palette.mode) { stockRebateMeta(stock, palette) }
    val shape = RoundedCornerShape(4.dp)

    Column(
        modifier = modifier
            .width(if (compact) 62.dp else 84.dp)
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(if (highlighted) palette.elev else palette.surface)
            .border(
                width = if (highlighted) 1.25.dp else 0.75.dp,
                color = if (highlighted) palette.signal else palette.line,
                shape = shape,
            )
            .padding(horizontal = 6.dp, vertical = 4.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        val sprocket = if (highlighted) palette.signal.copy(alpha = 0.72f) else palette.lineStrong
        val count = if (compact) 4 else 8
        SprocketRow(sprocket, count)
        val speed: @Composable () -> Unit = {
            Text(
                text = meta.speed,
                fontSize = when {
                    compact -> 12.sp
                    meta.speed.length > 3 -> 13.sp
                    else -> 16.sp
                },
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                letterSpacing = 0.sp,
                lineHeight = if (compact) 15.sp else 18.sp,
                color = palette.ink,
                maxLines = 1,
            )
        }
        val chemistry: @Composable () -> Unit = {
            Text(
                text = meta.chemistry,
                fontSize = 8.sp,
                lineHeight = 11.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = if (highlighted) palette.signal else palette.ink2,
                maxLines = 1,
            )
        }
        if (compact) {
            chemistry()
            speed()
        } else {
            Row(
                modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                speed()
                Column(horizontalAlignment = Alignment.End) {
                    chemistry()
                    Text(
                        text = meta.illuminant,
                        fontSize = 8.sp,
                        lineHeight = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = palette.ink2,
                        maxLines = 1,
                    )
                }
            }
        }
        SprocketRow(sprocket, count)
    }
}

@Composable
private fun SprocketRow(color: Color, count: Int = 5) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(if (count <= 4) 3.dp else 4.dp),
    ) {
        repeat(count) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(if (count <= 4) 2.5.dp else 3.dp)
                    .clip(RoundedCornerShape(1.dp))
                    .background(color),
            )
        }
    }
}

/**
 * Sensitivity and mounted filter transmission share one linear wavelength scale.
 * The graph stays dark even when the surrounding rail is on the light table.
 */
@Composable
fun SpectralSensitivityCard(
    stock: Stock,
    mountedFilter: LensFilter?,
    mountedBWFilter: BWContrastFilter? = null,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val scope = DarkroomPalette
    val filterTag = if (stock.isBW) mountedBWFilter?.shortTitle else mountedFilter?.code
    val density = LocalDensity.current
    val textMeasurer = rememberTextMeasurer()
    val axisStyle = TextStyle(fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = scope.ink2)
    val labels = remember(density, textMeasurer) {
        (400..700 step 100).associateWith { nm -> textMeasurer.measure(nm.toString(), axisStyle) }
    }
    val unit = remember(density, textMeasurer) { textMeasurer.measure("nm", axisStyle) }

    // Pre-normalize 81λ sensitivity & Wratten filter curves once per stock/filter change.
    val normalizedCurves = remember(stock.id) {
        val baseline = stock.baseline?.sensitivity
        if (baseline != null && baseline.size >= 3 && baseline.all { it.size >= 8 }) {
            var minV = Double.POSITIVE_INFINITY
            var maxV = Double.NEGATIVE_INFINITY
            for (ch in 0 until 3) {
                for (raw in baseline[ch]) {
                    if (raw < minV) minV = raw
                    if (raw > maxV) maxV = raw
                }
            }
            if (!minV.isFinite()) minV = 0.0
            if (!maxV.isFinite() || maxV < minV + 0.05) maxV = minV + 0.05
            val span = maxV - minV
            // Order: B (2), G (1), R (0) from back to front
            listOf(2, 1, 0).map { ch ->
                val series = baseline[ch]
                FloatArray(series.size) { i -> ((series[i] - minV) / span).coerceIn(0.0, 1.0).toFloat() }
            }
        } else {
            val peaks = listOf(0.20 to 0.09, 0.48 to 0.10, 0.74 to 0.09)
            peaks.mapIndexed { idx, (centerNorm, widthNorm) ->
                val peakH = 0.78 + idx * 0.06
                FloatArray(81) { s ->
                    val t = s / 80.0
                    val z = (t - centerNorm) / widthNorm
                    (peakH * exp(-0.5 * z * z)).toFloat()
                }
            }
        }
    }
    val filterTransmittance = remember(mountedFilter) {
        mountedFilter?.let { f ->
            FloatArray(31) { i -> (f.rawTransmittance(i) / 100.0).coerceIn(0.0, 1.0).toFloat() }
        }
    }
    val dashEffect = remember(density) {
        with(density) { PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()), 0f) }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(palette.well)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        val caption = TextStyle(
            fontSize = 9.sp, lineHeight = 12.sp, fontFamily = FontFamily.Monospace,
            letterSpacing = 0.9.sp, color = scope.ink2,
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = if (stock.isBW) "SILVER HALIDE" else "SPECTRAL SENSITIVITY",
                style = caption,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (filterTag != null) Text(filterTag, style = caption, color = palette.wellSignal)
            Text("81λ", style = caption)
        }
        Canvas(modifier = Modifier.fillMaxWidth().height(148.dp)) {
            val w = size.width
            val h = size.height - labels.values.first().size.height - 4.dp.toPx()
            val rule = 0.5.dp.toPx()
            for (nm in 400..750 step 50) {
                val x = w * ((nm - 380) / 400f)
                val major = nm % 100 == 0
                drawLine(
                    if (major) scope.line else scope.lineStrong,
                    Offset(x, if (major) 0f else h - 3.dp.toPx()), Offset(x, h), strokeWidth = rule,
                )
                labels[nm]?.let { label ->
                    drawText(label, topLeft = Offset(x - label.size.width / 2f, h + 4.dp.toPx()))
                }
            }
            drawText(unit, topLeft = Offset(w - unit.size.width, h + 4.dp.toPx()))
            drawLine(scope.line, Offset(0f, h / 2), Offset(w, h / 2), strokeWidth = rule)
            drawLine(scope.lineStrong, Offset(0f, h), Offset(w, h), strokeWidth = rule)

            if (stock.isBW) {
                // Authentic single silver-halide emulsion sensitivity curve
                fun bwSensitivity(nm: Double): Double {
                    fun sig(x: Double) = 1.0 / (1.0 + exp(-x))
                    return when (stock.id) {
                        "ortho80" -> (0.95 * sig((nm - 385.0) / 8.0) * (1.0 - sig((nm - 572.0) / 6.5)) +
                            0.18 * exp(-0.5 * ((nm - 545.0) / 28.0).let { it * it })).coerceIn(0.0, 1.0)
                        "acros100" -> (0.92 * sig((nm - 390.0) / 9.0) * (1.0 - sig((nm - 635.0) / 10.0)) +
                            0.10 * exp(-0.5 * ((nm - 540.0) / 45.0).let { it * it })).coerceIn(0.0, 1.0)
                        "delta100" -> (0.90 * sig((nm - 390.0) / 9.0) * (1.0 - sig((nm - 655.0) / 10.0))).coerceIn(0.0, 1.0)
                        "hp5plus", "doublex5222" -> (0.92 * sig((nm - 390.0) / 9.0) * (1.0 - sig((nm - 665.0) / 11.0))).coerceIn(0.0, 1.0)
                        else -> (0.94 * sig((nm - 390.0) / 9.0) * (1.0 - sig((nm - 660.0) / 10.0))).coerceIn(0.0, 1.0)
                    }
                }
                val fillPath = Path().apply { moveTo(0f, h - 2f) }
                val strokePath = Path()
                for (s in 0..80) {
                    val nm = 380.0 + s * 5.0
                    val t = s / 80.0
                    val v = bwSensitivity(nm)
                    val px = (t * w).toFloat()
                    val py = h - 4f - (v * (h - 10f)).toFloat()
                    fillPath.lineTo(px, py)
                    if (s == 0) strokePath.moveTo(px, py) else strokePath.lineTo(px, py)
                }
                fillPath.lineTo(w, h - 2f)
                fillPath.close()
                drawPath(fillPath, color = scope.ink.copy(alpha = 0.07f))
                drawPath(strokePath, color = scope.ink.copy(alpha = 0.90f), style = Stroke(width = 1.15.dp.toPx()))

                if (mountedBWFilter != null) {
                    fun wrattenT(nm: Double): Double {
                        fun sig(x: Double) = 1.0 / (1.0 + exp(-x))
                        return when (mountedBWFilter) {
                            BWContrastFilter.W8 -> 0.92 * sig((nm - 485.0) / 8.0)
                            BWContrastFilter.W21 -> 0.92 * sig((nm - 555.0) / 7.0)
                            BWContrastFilter.W25 -> 0.92 * sig((nm - 595.0) / 6.5)
                            BWContrastFilter.W11 -> (0.76 * exp(-0.5 * ((nm - 530.0) / 48.0).let { it * it }) +
                                0.08 * sig((nm - 680.0) / 15.0)).coerceIn(0.0, 0.92)
                        }
                    }
                    val filterColor = when (mountedBWFilter) {
                        BWContrastFilter.W8 -> Color(0xFFEBC846)
                        BWContrastFilter.W21 -> Color(0xFFE8862D)
                        BWContrastFilter.W25 -> Color(0xFFD93F35)
                        BWContrastFilter.W11 -> Color(0xFF4CA86B)
                    }
                    val fPath = Path()
                    for (s in 0..80) {
                        val nm = 380.0 + s * 5.0
                        val px = ((s / 80.0) * w).toFloat()
                        val py = h - 4f - (wrattenT(nm) * (h - 10f)).toFloat()
                        if (s == 0) fPath.moveTo(px, py) else fPath.lineTo(px, py)
                    }
                    drawPath(
                        path = fPath,
                        color = filterColor.copy(alpha = 0.92f),
                        style = Stroke(width = 1.15.dp.toPx(), pathEffect = dashEffect),
                    )
                }
            } else {
                val colors = listOf(scope.curveBlue, scope.curveGreen, scope.curveRed)
                normalizedCurves.forEachIndexed { idx, series ->
                    val col = colors[idx]
                    val lastIdx = series.lastIndex.coerceAtLeast(1).toFloat()
                    val fillPath = Path().apply { moveTo(0f, h - 2f) }
                    val strokePath = Path()
                    for (i in series.indices) {
                        val px = (i / lastIdx) * w
                        val py = h - 4f - series[i] * (h - 10f)
                        fillPath.lineTo(px, py)
                        if (i == 0) strokePath.moveTo(px, py) else strokePath.lineTo(px, py)
                    }
                    fillPath.lineTo(w, h - 2f)
                    fillPath.close()
                    drawPath(fillPath, color = col.copy(alpha = 0.07f))
                    drawPath(strokePath, color = col.copy(alpha = 0.90f), style = Stroke(width = 1.15.dp.toPx()))
                }

                // Live dashed Wratten filter transmittance curve overlay (mapped 400..700nm into 380..780nm)
                if (filterTransmittance != null) {
                    val filterPath = Path()
                    for (i in filterTransmittance.indices) {
                        val nm = 400.0 + i * 10.0
                        val tX = ((nm - 380.0) / 400.0).coerceIn(0.0, 1.0)
                        val px = (tX * w).toFloat()
                        val py = h - 4f - filterTransmittance[i] * (h - 10f)
                        if (i == 0) filterPath.moveTo(px, py) else filterPath.lineTo(px, py)
                    }
                    drawPath(
                        path = filterPath,
                        color = scope.ink.copy(alpha = 0.85f),
                        style = Stroke(width = 1.15.dp.toPx(), pathEffect = dashEffect),
                    )
                }
            }
        }
    }
}

/**
 * 41-tick etched 1 dp micrometer caliper track with center baseline dot and symmetric
 * chevron + hairline needle. Rebate Gold ONLY when `focused == true`; crisp ink on
 * secondary tracks.
 */
@Composable
fun OpticalCaliperSlider(
    value: Float,
    minVal: Float,
    maxVal: Float,
    defaultVal: Float,
    focused: Boolean,
    step: Float = 0f,
    onChange: (Float) -> Unit,
    onCommit: ((Float) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val span = (maxVal - minVal).coerceAtLeast(1e-5f)
    val latestOnChange by rememberUpdatedState(onChange)
    val latestOnCommit by rememberUpdatedState(onCommit)
    var lastSnap by remember { mutableIntStateOf(Int.MIN_VALUE) }

    fun snap(raw: Float): Float {
        val clamped = raw.coerceIn(minVal, maxVal)
        return if (step > 0f) ((clamped / step).roundToInt() * step).coerceIn(minVal, maxVal) else clamped
    }

    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(26.dp)
            .pointerInput(minVal, maxVal, defaultVal, step) {
                detectTapGestures(
                    onDoubleTap = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        latestOnChange(defaultVal)
                        latestOnCommit?.invoke(defaultVal)
                    },
                    onTap = { pt ->
                        val pad = 8.dp.toPx()
                        val usable = (size.width - pad * 2f).coerceAtLeast(1f)
                        val f = ((pt.x - pad) / usable).coerceIn(0f, 1f)
                        val v = snap(minVal + f * span)
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        latestOnChange(v)
                        latestOnCommit?.invoke(v)
                    },
                )
            }
            .pointerInput(minVal, maxVal, step) {
                var liveVal = value
                detectHorizontalDragGestures(
                    onDragStart = { pt ->
                        lastSnap = Int.MIN_VALUE
                        val pad = 8.dp.toPx()
                        val usable = (size.width - pad * 2f).coerceAtLeast(1f)
                        val f = ((pt.x - pad) / usable).coerceIn(0f, 1f)
                        liveVal = snap(minVal + f * span)
                        latestOnChange(liveVal)
                    },
                    onHorizontalDrag = { change, _ ->
                        change.consume()
                        val pad = 8.dp.toPx()
                        val usable = (size.width - pad * 2f).coerceAtLeast(1f)
                        val f = ((change.position.x - pad) / usable).coerceIn(0f, 1f)
                        val v = snap(minVal + f * span)
                        liveVal = v
                        val idx = (v / step.coerceAtLeast(span / 40f)).roundToInt()
                        if (idx != lastSnap) {
                            lastSnap = idx
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        }
                        latestOnChange(v)
                    },
                    onDragEnd = { latestOnCommit?.invoke(liveVal) },
                    onDragCancel = { latestOnCommit?.invoke(liveVal) },
                )
            },
    ) {
        val pad = 8.dp.toPx()
        val usable = (size.width - pad * 2f).coerceAtLeast(1f)
        val midY = size.height * 0.56f
        val norm = ((value - minVal) / span).coerceIn(0f, 1f)
        val defNorm = ((defaultVal - minVal) / span).coerceIn(0f, 1f)
        val loSpan = min(defNorm, norm)
        val hiSpan = max(defNorm, norm)

        // 41 etched micrometer ticks (0..40)
        for (i in 0..40) {
            val t = i / 40f
            val x = pad + t * usable
            val major = i % 10 == 0
            val mid = !major && i % 5 == 0
            val inSpan = t >= loSpan - 0.008f && t <= hiSpan + 0.008f
            val tickH = when {
                major -> 11.dp.toPx()
                mid -> 7.5.dp.toPx()
                else -> 4.dp.toPx()
            }
            val alpha = when {
                inSpan -> 0.88f
                major -> 0.44f
                else -> 0.22f
            }
            drawRect(
                color = palette.ink.copy(alpha = alpha),
                topLeft = Offset(x - 0.5.dp.toPx(), midY - tickH / 2f),
                size = Size(1.dp.toPx(), tickH),
            )
        }

        // Center/default baseline dot
        val defX = pad + defNorm * usable
        drawCircle(
            color = palette.ink.copy(alpha = 0.72f),
            radius = 1.6.dp.toPx(),
            center = Offset(defX, size.height - 2.5.dp.toPx()),
        )

        // Symmetric chevron + hairline needle (Rebate Gold ONLY on focused track; crisp ink on secondary!)
        val cx = pad + norm * usable
        val needleColor = if (focused) palette.signal else palette.ink.copy(alpha = 0.94f)
        val capHalf = 3.6.dp.toPx()
        val capH = 4.6.dp.toPx()
        val chevron = Path().apply {
            moveTo(cx - capHalf, 1.dp.toPx())
            lineTo(cx + capHalf, 1.dp.toPx())
            lineTo(cx, 1.dp.toPx() + capH)
            close()
        }
        drawPath(chevron, color = needleColor)
        drawRect(
            color = needleColor,
            topLeft = Offset(cx - 0.85.dp.toPx(), 4.5.dp.toPx()),
            size = Size(1.7.dp.toPx(), size.height - 7.5.dp.toPx()),
        )
    }
}

/**
 * Precision monochrome anodized switch (keeps Rebate Gold strictly for measurement fiducials).
 */
@Composable
fun OpticalMeterSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val thumbOffset by animateDpAsState(
        targetValue = if (checked) 17.dp else 2.dp,
        animationSpec = tween(durationMillis = 140),
        label = "meterSwitchThumb",
    )

    Box(
        modifier = modifier
            .clickable(enabled = enabled, role = Role.Switch) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onCheckedChange(!checked)
            }
            .semantics {
                selected = checked
                stateDescription = if (checked) "On" else "Off"
            }
            .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .padding(horizontal = 6.dp, vertical = 13.5.dp)
            .size(width = 36.dp, height = 21.dp)
            .clip(CircleShape)
            .background(if (checked) palette.invBg else palette.elev)
            .border(1.dp, if (checked) palette.invBg else palette.lineStrong, CircleShape),
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(
            modifier = Modifier
                .offset(x = thumbOffset)
                .size(15.dp)
                .clip(CircleShape)
                .background(if (checked) palette.invInk else palette.ink2),
        )
    }
}

internal val OpticalDockHeight = 48.dp

/**
 * Frosted smoked-glass floating pill dock (`rgba(16,16,20,0.82)`, `1 dp` hairline rim)
 * for gallery inspection controls and contact sheet batch actions.
 */
@Composable
fun OpticalFloatingDock(
    modifier: Modifier = Modifier,
    content: @Composable RowScope.() -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(palette.glass)
            .border(1.dp, palette.glassLine, CircleShape)
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

@Composable
fun OpticalDockButton(
    label: String,
    active: Boolean = false,
    accent: Boolean = false,
    uppercase: Boolean = true,
    leading: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val ink = DarkroomPalette.ink
    val bg = if (active || accent) ink.copy(alpha = 0.14f) else Color.Transparent
    val fg = when {
        accent -> palette.wellSignal
        active -> ink
        else -> ink.copy(alpha = 0.74f)
    }
    Row(
        modifier = Modifier
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { if (active) selected = true }
            .sizeIn(minWidth = 48.dp, minHeight = OpticalDockHeight)
            .padding(horizontal = 1.dp, vertical = 8.dp)
            .clip(CircleShape)
            .background(bg)
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
    ) {
        if (leading != null) leading()
        Text(
            text = if (uppercase) label.uppercase() else label,
            fontSize = 9.5.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = if (active || accent) FontWeight.SemiBold else FontWeight.Medium,
            letterSpacing = 0.85.sp,
            color = fg,
            maxLines = 1,
        )
    }
}

@Composable
fun OpticalDockDivider() {
    Box(
        modifier = Modifier
            .padding(horizontal = 1.dp)
            .width(1.dp)
            .height(14.dp)
            .background(Color.White.copy(alpha = 0.16f)),
    )
}

@Immutable
data class OpticalLedgerEntry(
    val label: String,
    val value: String,
    val emphasized: Boolean = false,
    val labelColor: Color? = null,
    val valueColor: Color? = null,
)

/** Equal-width telemetry columns (`MANUAL / LAB / TOTAL`, `MIRED / FACTOR / KELVIN`, etc.). */
@Composable
fun OpticalLedger(
    entries: List<OpticalLedgerEntry>,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    Row(
        modifier = modifier.fillMaxWidth().heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        entries.forEachIndexed { idx, item ->
            if (idx > 0) {
                Box(Modifier.width(0.5.dp).height(28.dp).background(palette.line))
            }
            Column(modifier = Modifier.weight(1f).padding(start = if (idx > 0) 12.dp else 0.dp)) {
                Text(
                    text = item.label.uppercase(),
                    fontSize = 9.sp,
                    lineHeight = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 1.0.sp,
                    color = item.labelColor ?: palette.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    text = item.value,
                    fontSize = 12.sp,
                    lineHeight = 16.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = if (item.emphasized) FontWeight.SemiBold else FontWeight.Medium,
                    color = item.valueColor ?: if (item.emphasized) palette.signal else palette.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** Crisp 9 dp optical corner fiducials framing a photograph in the darkroom photo well. */
@Composable
fun OpticalFiducialsOverlay(
    modifier: Modifier = Modifier,
    inset: Dp = 6.dp,
    arm: Dp = 9.dp,
) {
    Canvas(modifier = modifier.fillMaxSize()) {
        val m = inset.toPx()
        val a = arm.toPx()
        val stroke = 1.dp.toPx()
        val col = Color.White.copy(alpha = 0.18f)
        // TL
        drawLine(col, Offset(m, m), Offset(m + a, m), stroke)
        drawLine(col, Offset(m, m), Offset(m, m + a), stroke)
        // TR
        drawLine(col, Offset(size.width - m, m), Offset(size.width - m - a, m), stroke)
        drawLine(col, Offset(size.width - m, m), Offset(size.width - m, m + a), stroke)
        // BL
        drawLine(col, Offset(m, size.height - m), Offset(m + a, size.height - m), stroke)
        drawLine(col, Offset(m, size.height - m), Offset(m, size.height - m - a), stroke)
        // BR
        drawLine(col, Offset(size.width - m, size.height - m), Offset(size.width - m - a, size.height - m), stroke)
        drawLine(col, Offset(size.width - m, size.height - m), Offset(size.width - m, size.height - m - a), stroke)
    }
}

@Composable
fun OpticalPill(
    text: String,
    active: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    accent: Boolean = false,
) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(6.dp)
    val bg = when {
        accent && active -> palette.signal
        active -> palette.invBg
        else -> palette.elev
    }
    val fg = when {
        !enabled -> palette.ink3
        accent && active -> palette.invInk
        active -> palette.invInk
        else -> palette.ink2
    }
    val borderColor = if (active) bg else palette.line

    Box(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .border(1.dp, borderColor, shape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 9.dp, vertical = 5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = text.uppercase(),
            fontSize = 9.5.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
            letterSpacing = 0.75.sp,
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun OpticalSegmentedBar(
    labels: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    unit: String? = null,
) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(6.dp)
    val segment = RoundedCornerShape(4.dp)
    Row(
        modifier = modifier.fillMaxWidth().clip(shape).background(palette.surface),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        labels.forEachIndexed { idx, label ->
            val active = idx == selectedIndex
            Box(
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 48.dp)
                    .clip(shape)
                    .clickable(role = Role.RadioButton) { onSelect(idx) }
                    .semantics {
                        selected = active
                        if (unit != null) contentDescription = "$label $unit"
                    }
                    .padding(2.dp)
                    .then(
                        if (active) Modifier.background(palette.elev, segment).border(0.75.dp, palette.lineStrong, segment)
                        else Modifier,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = when {
                        unit == null -> label.uppercase()
                        active -> "$label $unit"
                        else -> label
                    },
                    fontSize = if (unit == null) 9.sp else 10.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                    letterSpacing = if (unit == null) 0.7.sp else 0.sp,
                    color = if (active) palette.ink else palette.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(horizontal = 3.dp),
                )
            }
        }
    }
}

/** The full set of gates stays visible without shrinking touch targets on narrower rails. */
@Composable
internal fun FilmGateSelector(gateMm: Double, onSelect: (Double) -> Unit) {
    val palette = LocalOpticalPalette.current
    val gates = FilmOptions.gates
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val columns = if (maxWidth >= 48.dp * gates.size) gates.size else 4
        Column(Modifier.clip(RoundedCornerShape(6.dp)).background(palette.surface)) {
            gates.chunked(columns).forEachIndexed { row, choices ->
                if (row > 0) Box(Modifier.fillMaxWidth().height(0.5.dp).background(palette.line))
                OpticalSegmentedBar(
                    labels = choices.map { it.toString() },
                    unit = "mm",
                    selectedIndex = choices.indexOfFirst { abs(gateMm - it) < 0.1 },
                    onSelect = { onSelect(choices[it].toDouble()) },
                )
            }
        }
    }
}

/** Mode-aware calibrated colors for text inputs inside Optical Instrument dialogs & sheets. */
@Composable
fun opticalTextFieldColors(): TextFieldColors {
    val palette = LocalOpticalPalette.current
    return OutlinedTextFieldDefaults.colors(
        focusedTextColor = palette.ink,
        unfocusedTextColor = palette.ink,
        disabledTextColor = palette.ink3,
        cursorColor = palette.signal,
        focusedBorderColor = palette.signal,
        unfocusedBorderColor = palette.lineStrong,
        errorBorderColor = palette.danger,
        focusedLabelColor = palette.signal,
        unfocusedLabelColor = palette.ink2,
        focusedSuffixColor = palette.ink2,
        unfocusedSuffixColor = palette.ink2,
        focusedContainerColor = palette.surface,
        unfocusedContainerColor = palette.surface,
    )
}
