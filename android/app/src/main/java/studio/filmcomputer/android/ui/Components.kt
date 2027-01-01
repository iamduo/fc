package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.R
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.LensFilter
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Size the mark by height at its native 30×26 proportions. */
@Composable
fun FilmComputerMark(size: Dp = 18.dp, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(R.drawable.film_computer_mark),
        contentDescription = null,
        contentScale = ContentScale.Fit,
        modifier = modifier.size(width = size * (30f / 26f), height = size),
    )
}

/**
 * Minimal rangefinder shutter mark for the Library header.
 */
@Composable
fun DarkroomShutterIcon(size: Dp = 17.dp, modifier: Modifier = Modifier) {
    val palette = LocalOpticalPalette.current
    Canvas(modifier = modifier.size(size)) {
        val r = this.size.minDimension * 0.5f
        val c = Offset(this.size.width * 0.5f, this.size.height * 0.5f)
        drawCircle(
            color = palette.ink,
            radius = r * 0.86f,
            center = c,
            style = Stroke(width = max(1.5f, this.size.minDimension * 0.085f)),
        )
        drawCircle(
            color = palette.signal,
            radius = r * 0.34f,
            center = c,
        )
    }
}

@Composable
fun PanelHeading(
    title: String,
    caption: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    val palette = LocalOpticalPalette.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                fontSize = 19.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = (-0.4).sp,
                color = palette.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    text = caption,
                    fontSize = 10.5.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.6.sp,
                    color = palette.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (trailing != null) trailing()
    }
}

@Composable
fun SectionCaption(title: String, modifier: Modifier = Modifier) {
    val palette = LocalOpticalPalette.current
    Text(
        text = title.uppercase(),
        fontSize = 9.5.sp,
        fontWeight = FontWeight.Medium,
        fontFamily = FontFamily.Monospace,
        letterSpacing = 1.15.sp,
        color = palette.ink2,
        modifier = modifier,
    )
}

@Composable
fun PanelOption(
    title: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    detail: String? = null,
    enabled: Boolean = true,
    isTab: Boolean = false,
    onClick: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Box(
        modifier = modifier
            .height(if (detail == null) 42.dp else 52.dp)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            modifier = Modifier.padding(horizontal = 4.dp),
        ) {
            Text(
                text = title,
                fontSize = 12.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    !enabled -> palette.ink3.copy(alpha = 0.45f)
                    selected -> palette.ink
                    else -> palette.ink2
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (detail != null) {
                Spacer(Modifier.height(1.dp))
                Text(
                    text = detail,
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = if (selected) palette.signal else palette.ink3,
                    maxLines = 1,
                )
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .height(if (selected) 2.dp else 0.5.dp)
                .background(
                    color = when {
                        !selected -> palette.line
                        isTab -> palette.ink
                        else -> palette.ink
                    },
                    shape = if (isTab && selected) CircleShape else RectangleShape,
                ),
        )
    }
}

/**
 * Precision monochrome anodized switch matching Optical Instrument v3.
 * Keeps Rebate Gold strictly reserved for measurement fiducials.
 */
@Composable
fun PanelSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    OpticalMeterSwitch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        modifier = modifier,
    )
}

@Composable
fun HairlineDivider(modifier: Modifier = Modifier) {
    val palette = LocalOpticalPalette.current
    HorizontalDivider(modifier = modifier, thickness = 1.dp, color = palette.line)
}

/** Dual-edge architectural ProofOutline (crisp outer white frame + dark inner keyline). */
internal fun Modifier.proofBorder(current: Boolean): Modifier =
    if (current) {
        border(1.5.dp, Color(0xFFF3F2EE)).border(2.5.dp, Color(0xFF09090B))
    } else {
        border(0.75.dp, Color(0x26FFFFFF))
    }

/** Optically centered Rebate Gold index chevron + hairline needle. */
private fun DrawScope.drawScaleIndex(x: Float, top: Float, height: Float, signal: Color) {
    val capHalf = 4.dp.toPx()
    val capH = 5.2.dp.toPx()
    val cap = Path().apply {
        moveTo(x - capHalf, top)
        lineTo(x + capHalf, top)
        lineTo(x, top + capH)
        close()
    }
    drawPath(cap, color = signal)
    drawRect(
        color = signal,
        topLeft = Offset(x - 0.75.dp.toPx(), top + 4.dp.toPx()),
        size = Size(1.5.dp.toPx(), max(4.dp.toPx(), height - 4.dp.toPx())),
    )
}

internal val AxisHeaderHeight = 48.dp
internal val RulerHeight = 46.dp
internal val RangeHeight = 16.dp
internal val ProofSpacing = 4.dp
internal const val ProofAspect = 1.24f

/**
 * Continuous scrollable etched Vernier tape ruler: fixed centered Rebate Gold index,
 * 10 decimal subdivisions per fine step, unclamped drag across the full domain,
 * tap-to-tick, and flanking non-overlapping step buttons.
 */
@Composable
fun DarkroomRuler(
    axis: Control,
    title: String,
    stops: List<Double>,
    value: Double,
    onPreview: (Double) -> Unit,
    onCommit: (Double) -> Unit,
    onStep: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val lowDomain = min(-axis.limit, value)
    val highDomain = max(axis.limit, value)
    val canDec = abs(axis.bounded(value - axis.step, value) - value) > 1e-5
    val canInc = abs(axis.bounded(value + axis.step, value) - value) > 1e-5

    fun clampSnap(raw: Double): Double {
        val clamped = raw.coerceIn(lowDomain, highDomain)
        return axis.round2(clamped).coerceIn(lowDomain, highDomain)
    }

    val currentValState = rememberUpdatedState(value)
    val onPreviewState = rememberUpdatedState(onPreview)
    val onCommitState = rememberUpdatedState(onCommit)

    Row(
        modifier = modifier.fillMaxWidth().height(RulerHeight),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(width = 34.dp, height = RulerHeight)
                .clickable(enabled = canDec) {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onStep(-1)
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Default.ChevronLeft,
                contentDescription = "Decrease $title",
                tint = if (canDec) palette.ink2 else palette.ink3.copy(alpha = 0.28f),
                modifier = Modifier.size(17.dp),
            )
        }

        val textMeasurer = rememberTextMeasurer()

        Canvas(
            modifier = Modifier
                .weight(1f)
                .height(RulerHeight)
                .pointerInput(axis, lowDomain, highDomain) {
                    detectTapGestures { pt ->
                        val w = size.width.toFloat().coerceAtLeast(1f)
                        val midX = w / 2f
                        val stepPx = (w / 5.2f).coerceIn(48.dp.toPx(), 92.dp.toPx())
                        val cur = currentValState.value
                        val raw = cur + ((pt.x - midX) / stepPx) * axis.step
                        val nearestMajor = kotlin.math.round(raw / axis.step) * axis.step
                        val majorX = midX + (((nearestMajor - cur) / axis.step) * stepPx).toFloat()
                        val target = if (abs(pt.x - majorX) <= 13.dp.toPx() && nearestMajor in lowDomain..highDomain) {
                            clampSnap(nearestMajor)
                        } else {
                            clampSnap(raw)
                        }
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onCommitState.value(target)
                    }
                }
                .pointerInput(axis, lowDomain, highDomain) {
                    var startVal = currentValState.value
                    var liveVal = startVal
                    var accumDx = 0f
                    var lastStop = (startVal / axis.step).roundToInt()
                    detectHorizontalDragGestures(
                        onDragStart = {
                            startVal = currentValState.value
                            liveVal = startVal
                            accumDx = 0f
                            lastStop = (startVal / axis.step).roundToInt()
                        },
                        onHorizontalDrag = { change, dragAmount ->
                            change.consume()
                            accumDx += dragAmount
                            val w = size.width.toFloat().coerceAtLeast(1f)
                            val stepPx = (w / 5.2f).coerceIn(48.dp.toPx(), 92.dp.toPx())
                            val raw = startVal - (accumDx / stepPx) * axis.step
                            val next = clampSnap(raw)
                            if (abs(next - liveVal) > 1e-8) {
                                val stopIdx = (next / axis.step).roundToInt()
                                val crossedZero = (liveVal < -1e-8 && next >= 0.0) || (liveVal > 1e-8 && next <= 0.0)
                                val hitEnd = (next <= lowDomain + 1e-8 && liveVal > lowDomain + 1e-8) ||
                                    (next >= highDomain - 1e-8 && liveVal < highDomain - 1e-8)
                                val crossedMajor = stopIdx != lastStop && abs(next - stopIdx * axis.step) < 0.015
                                if (crossedZero || hitEnd || crossedMajor) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                }
                                lastStop = stopIdx
                                liveVal = next
                                onPreviewState.value(liveVal)
                            }
                        },
                        onDragEnd = { onCommitState.value(liveVal) },
                        onDragCancel = { onCommitState.value(startVal) },
                    )
                },
        ) {
            val w = size.width
            val midX = w / 2f
            val stepPx = (w / 5.2f).coerceIn(48.dp.toPx(), 92.dp.toPx())
            val subdivisions = 10
            val minorStep = axis.step / subdivisions
            val tickTop = 8.dp.toPx()
            val fadePx = 22.dp.toPx()

            val halfSpan = (midX / stepPx) * axis.step
            val visLo = max(lowDomain, value - halfSpan - minorStep)
            val visHi = min(highDomain, value + halfSpan + minorStep)
            val kMin = kotlin.math.ceil((visLo - 1e-9) / minorStep).toInt()
            val kMax = kotlin.math.floor((visHi + 1e-9) / minorStep).toInt()

            for (k in kMin..kMax) {
                val v = k * minorStep
                if (v < lowDomain - 1e-7 || v > highDomain + 1e-7) continue
                val x = midX + (((v - value) / axis.step) * stepPx).toFloat()
                if (x < -20f || x > w + 20f) continue
                val edgeDist = min(x, w - x)
                val fade = (edgeDist / fadePx).coerceIn(0f, 1f)
                val major = (k % subdivisions) == 0
                val half = !major && (k % (subdivisions / 2) == 0)
                val isZero = k == 0
                val isEnd = abs(v - lowDomain) < minorStep * 0.45 || abs(v - highDomain) < minorStep * 0.45
                val tickH = when {
                    isEnd -> 13.dp.toPx()
                    major -> 12.dp.toPx()
                    half -> 8.dp.toPx()
                    else -> 4.5.dp.toPx()
                }
                val tickW = when {
                    isEnd -> 1.8.dp.toPx()
                    isZero -> 1.4.dp.toPx()
                    else -> 0.9.dp.toPx()
                }
                val alpha = (if (isEnd || major) 0.90f else if (half) 0.48f else 0.24f) * fade
                if (alpha > 0.01f) {
                    drawRect(
                        color = palette.ink.copy(alpha = alpha),
                        topLeft = Offset(x - tickW / 2f, tickTop),
                        size = Size(tickW, tickH),
                    )
                }
                if (major && fade > 0.18f) {
                    val nearCenter = abs(v - value) < axis.step * 0.14
                    val textLayout = textMeasurer.measure(
                        text = axis.shortLabel(v, unit = false),
                        style = TextStyle(
                            fontSize = 9.5.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = if (nearCenter) FontWeight.SemiBold else FontWeight.Normal,
                            color = (if (nearCenter) palette.ink else palette.ink2).copy(alpha = fade),
                        ),
                    )
                    drawText(
                        textLayoutResult = textLayout,
                        topLeft = Offset(x - textLayout.size.width / 2f, size.height - textLayout.size.height - 2.dp.toPx()),
                    )
                }
            }

            // Explicit end-stop ticks if bounds aren't aligned to minor ticks.
            for (end in listOf(lowDomain, highDomain)) {
                val ex = midX + (((end - value) / axis.step) * stepPx).toFloat()
                if (ex in 0f..w) {
                    val fade = (min(ex, w - ex) / fadePx).coerceIn(0f, 1f)
                    drawRect(
                        color = palette.ink.copy(alpha = 0.90f * fade),
                        topLeft = Offset(ex - 0.9.dp.toPx(), tickTop),
                        size = Size(1.8.dp.toPx(), 13.dp.toPx()),
                    )
                }
            }

            // Fixed centered Rebate Gold index needle.
            drawScaleIndex(midX, 1.dp.toPx(), 18.dp.toPx(), palette.signal)
        }

        Box(
            modifier = Modifier
                .size(width = 34.dp, height = RulerHeight)
                .clickable(enabled = canInc) {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onStep(1)
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Default.ChevronRight,
                contentDescription = "Increase $title",
                tint = if (canInc) palette.ink2 else palette.ink3.copy(alpha = 0.28f),
                modifier = Modifier.size(17.dp),
            )
        }
    }
}

/**
 * Slim read-only full-range overview rail directly beneath the Vernier tape.
 */
@Composable
fun DarkroomRangeTrack(
    axis: Control,
    stops: List<Double>,
    value: Double,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val low = min(-axis.limit, value)
    val high = max(axis.limit, value)
    val span = (high - low).coerceAtLeast(1e-8)

    Row(
        modifier = modifier.fillMaxWidth().height(RangeHeight),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = axis.shortLabel(low, unit = false),
            fontSize = 8.5.sp,
            fontFamily = FontFamily.Monospace,
            color = palette.ink3,
            modifier = Modifier.width(28.dp),
        )

        Canvas(
            modifier = Modifier
                .weight(1f)
                .height(RangeHeight),
        ) {
            val midY = size.height * 0.5f
            fun pos(v: Double): Float = (((v - low) / span).coerceIn(0.0, 1.0) * size.width).toFloat()

            drawLine(
                color = palette.ink.copy(alpha = 0.14f),
                start = Offset(0f, midY),
                end = Offset(size.width, midY),
                strokeWidth = 1.dp.toPx(),
            )

            if (low <= 0.0 && high >= 0.0) {
                val zx = pos(0.0)
                drawLine(
                    color = palette.ink.copy(alpha = 0.42f),
                    start = Offset(zx, midY - 3.dp.toPx()),
                    end = Offset(zx, midY + 3.dp.toPx()),
                    strokeWidth = 1.dp.toPx(),
                )
            }

            if (stops.isNotEmpty()) {
                val winStart = pos(stops.first())
                val winEnd = pos(stops.last())
                drawRoundRect(
                    color = palette.ink.copy(alpha = 0.18f),
                    topLeft = Offset(winStart, midY - 1.5.dp.toPx()),
                    size = Size(max(4.dp.toPx(), winEnd - winStart), 3.dp.toPx()),
                    cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx()),
                )
            }

            val mx = pos(value)
            drawRoundRect(
                color = palette.signal,
                topLeft = Offset(mx - 1.25.dp.toPx(), midY - 4.dp.toPx()),
                size = Size(2.5.dp.toPx(), 8.dp.toPx()),
                cornerRadius = CornerRadius(1.dp.toPx(), 1.dp.toPx()),
            )
        }

        Text(
            text = axis.shortLabel(high, unit = axis.ev),
            fontSize = 8.5.sp,
            fontFamily = FontFamily.Monospace,
            color = palette.ink3,
            modifier = Modifier.padding(start = 6.dp),
        )
    }
}

/** Calibrated 41-tick etched optical caliper scale for Camera EV and Film Finish controls. */
@Composable
fun PrecisionScaleTrack(
    value: Float,
    minVal: Float,
    maxVal: Float,
    defaultVal: Float,
    majorCount: Int,
    minorPerMajor: Int,
    step: Float,
    onChange: (Float) -> Unit,
    focused: Boolean = true,
    modifier: Modifier = Modifier,
) {
    OpticalCaliperSlider(
        value = value,
        minVal = minVal,
        maxVal = maxVal,
        defaultVal = defaultVal,
        focused = focused,
        step = step,
        onChange = onChange,
        modifier = modifier,
    )
}

@Composable
fun FilterRingIcon(
    filter: LensFilter,
    seated: Boolean,
    size: Dp = 44.dp,
    modifier: Modifier = Modifier,
) {
    MachinedFilterRing(
        filter = filter,
        seated = seated,
        size = size,
        modifier = modifier,
    )
}

@Composable
fun SpectralCurveCanvas(
    curves: List<List<Double>>,
    colors: List<Color>,
    minY: Double,
    maxY: Double,
    modifier: Modifier = Modifier,
    highlightIndex: Int? = null,
    baselineCurves: List<List<Double>>? = null,
) {
    val palette = LocalOpticalPalette.current
    Canvas(modifier = modifier.background(palette.surface)) {
        val w = size.width
        val h = size.height
        val pad = 10f
        val plotW = (w - pad * 2).coerceAtLeast(1f)
        val plotH = (h - pad * 2).coerceAtLeast(1f)

        val gridColor = if (palette.isLight) Color(0x16151517) else Color(0x14FFFFFF)
        for (i in 0..4) {
            val y = pad + plotH * (i / 4f)
            drawLine(gridColor, Offset(pad, y), Offset(w - pad, y), strokeWidth = 1f)
        }
        for (i in 0..6) {
            val x = pad + plotW * (i / 6f)
            drawLine(gridColor, Offset(x, pad), Offset(x, h - pad), strokeWidth = 1f)
        }

        fun drawSeries(series: List<Double>, color: Color, stroke: Float, alpha: Float, dashed: Boolean) {
            if (series.size < 2) return
            val path = Path()
            val span = (maxY - minY).coerceAtLeast(1e-6)
            for (i in series.indices) {
                val x = pad + plotW * (i.toFloat() / (series.size - 1))
                val normY = ((series[i] - minY) / span).coerceIn(0.0, 1.0)
                val y = pad + plotH * (1f - normY.toFloat())
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(
                path,
                color = color.copy(alpha = alpha),
                style = Stroke(
                    width = stroke,
                    pathEffect = if (dashed) PathEffect.dashPathEffect(floatArrayOf(10f, 7f), 0f) else null,
                ),
            )
        }

        baselineCurves?.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { palette.ink2 }, stroke = 1.6f, alpha = 0.40f, dashed = true)
        }
        curves.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { palette.curveAmber }, stroke = 2.6f, alpha = 0.95f, dashed = false)
        }

        if (highlightIndex != null && curves.isNotEmpty() && curves[0].size > 1) {
            val n = curves[0].size
            val clamped = highlightIndex.coerceIn(0, n - 1)
            val x = pad + plotW * (clamped.toFloat() / (n - 1))
            drawLine(palette.signal.copy(alpha = 0.58f), Offset(x, pad), Offset(x, h - pad), strokeWidth = 1.4.dp.toPx())
            val primary = curves.last()
            if (clamped < primary.size) {
                val span = (maxY - minY).coerceAtLeast(1e-6)
                val normY = ((primary[clamped] - minY) / span).coerceIn(0.0, 1.0)
                val y = pad + plotH * (1f - normY.toFloat())
                drawCircle(palette.signal, radius = 4.5.dp.toPx(), center = Offset(x, y))
                drawCircle(Color.White, radius = 7.5.dp.toPx(), center = Offset(x, y), style = Stroke(1.3.dp.toPx()))
            }
        }
    }
}
