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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.StrokeCap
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
    Canvas(modifier = modifier.size(size)) {
        val r = this.size.minDimension * 0.5f
        val c = Offset(this.size.width * 0.5f, this.size.height * 0.5f)
        drawCircle(
            color = FcColors.Ink,
            radius = r * 0.86f,
            center = c,
            style = Stroke(width = max(1.5f, this.size.minDimension * 0.085f)),
        )
        drawCircle(
            color = FcColors.Marker,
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
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = (-0.45).sp,
                color = FcColors.Ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (caption != null) {
                Text(
                    text = caption,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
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
    Text(
        text = title.uppercase(),
        fontSize = 10.sp,
        fontWeight = FontWeight.Medium,
        fontFamily = FontFamily.Monospace,
        letterSpacing = 1.0.sp,
        color = FcColors.SilverDim,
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
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    !enabled -> FcColors.SilverDim.copy(alpha = 0.42f)
                    selected -> FcColors.Ink
                    else -> FcColors.Silver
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
                    color = if (selected) FcColors.Marker else FcColors.SilverDim,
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
                        !selected -> FcColors.Rule
                        isTab -> FcColors.Ink
                        else -> FcColors.Marker
                    },
                    shape = if (isTab && selected) CircleShape else RectangleShape,
                ),
        )
    }
}

/**
 * Exact Film Computer `Off | On` hairline switch matching native/iPad/Sources/Panels.swift (`PanelSwitch`).
 */
@Composable
fun PanelSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(modifier = modifier.width(96.dp)) {
        PanelOption(title = "Off", selected = !checked, modifier = Modifier.weight(1f)) {
            if (checked) onCheckedChange(false)
        }
        PanelOption(title = "On", selected = checked, modifier = Modifier.weight(1f)) {
            if (!checked) onCheckedChange(true)
        }
    }
}

@Composable
fun HairlineDivider(modifier: Modifier = Modifier) {
    HorizontalDivider(modifier = modifier, thickness = 0.5.dp, color = FcColors.Rule)
}

internal fun Modifier.proofBorder(current: Boolean): Modifier =
    if (current) {
        // The outer white stroke overlays the dark one, leaving a 1dp keyline inside.
        border(1.5.dp, FcColors.Ink).border(2.5.dp, FcColors.Stage)
    } else {
        border(0.5.dp, FcColors.Rule)
    }

/** Optically centered coral index needle matching native/Brand.swift FilmIdentity.drawIndex. */
private fun DrawScope.drawScaleIndex(x: Float, top: Float, height: Float) {
    val capHalf = 4.dp.toPx()
    val capH = 5.2.dp.toPx()
    val cap = Path().apply {
        moveTo(x - capHalf, top)
        lineTo(x + capHalf, top)
        lineTo(x, top + capH)
        close()
    }
    drawPath(cap, color = FcColors.Marker)
    drawRect(
        color = FcColors.Marker,
        topLeft = Offset(x - 0.75.dp.toPx(), top + 4.dp.toPx()),
        size = Size(1.5.dp.toPx(), max(4.dp.toPx(), height - 4.dp.toPx())),
    )
}

internal val AxisHeaderHeight = 46.dp
internal val RulerHeight = 46.dp
internal val RangeHeight = 16.dp
internal val ProofSpacing = 3.dp
internal const val ProofAspect = 1.18f

/**
 * Continuous scrollable Vernier tape ruler (Option A): fixed centered coral index,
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
    val haptic = LocalHapticFeedback.current
    val lowDomain = min(-axis.limit, value)
    val highDomain = max(axis.limit, value)
    val canDec = abs(axis.bounded(value - axis.step, value) - value) > 1e-5
    val canInc = abs(axis.bounded(value + axis.step, value) - value) > 1e-5

    fun clampSnap(raw: Double): Double {
        val clamped = raw.coerceIn(lowDomain, highDomain)
        return axis.round2(clamped).coerceIn(lowDomain, highDomain)
    }

    val currentValState = androidx.compose.runtime.rememberUpdatedState(value)
    val onPreviewState = androidx.compose.runtime.rememberUpdatedState(onPreview)
    val onCommitState = androidx.compose.runtime.rememberUpdatedState(onCommit)

    Row(
        modifier = modifier.fillMaxWidth().height(RulerHeight),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            modifier = Modifier
                .size(width = 38.dp, height = RulerHeight)
                .clickable(enabled = canDec) {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onStep(-1)
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Default.ChevronLeft,
                contentDescription = "Decrease $title",
                tint = if (canDec) FcColors.Silver else FcColors.Silver.copy(alpha = 0.24f),
                modifier = Modifier.size(18.dp),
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
                            // Dragging the tape left brings higher values under the centered needle.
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
                    major -> 11.5.dp.toPx()
                    half -> 8.dp.toPx()
                    else -> 4.5.dp.toPx()
                }
                val tickW = when {
                    isEnd -> 2.dp.toPx()
                    isZero -> 1.5.dp.toPx()
                    else -> 1.dp.toPx()
                }
                val alpha = (if (isEnd || major) 0.92f else if (half) 0.56f else 0.34f) * fade
                if (alpha > 0.01f) {
                    drawRect(
                        color = Color.White.copy(alpha = alpha),
                        topLeft = Offset(x - tickW / 2f, tickTop),
                        size = Size(tickW, tickH),
                    )
                }
                if (major && fade > 0.16f) {
                    val nearCenter = abs(v - value) < axis.step * 0.12
                    val textLayout = textMeasurer.measure(
                        text = axis.shortLabel(v, unit = false),
                        style = TextStyle(
                            fontSize = 10.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = if (nearCenter) FontWeight.SemiBold else FontWeight.Normal,
                            color = (if (nearCenter) FcColors.Ink else FcColors.Silver).copy(alpha = fade),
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
                        color = Color.White.copy(alpha = 0.92f * fade),
                        topLeft = Offset(ex - 1.dp.toPx(), tickTop),
                        size = Size(2.dp.toPx(), 13.dp.toPx()),
                    )
                }
            }

            // Fixed centered index needle.
            drawScaleIndex(midX, 1.5.dp.toPx(), 18.dp.toPx())
        }

        Box(
            modifier = Modifier
                .size(width = 38.dp, height = RulerHeight)
                .clickable(enabled = canInc) {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onStep(1)
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Default.ChevronRight,
                contentDescription = "Increase $title",
                tint = if (canInc) FcColors.Silver else FcColors.Silver.copy(alpha = 0.24f),
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

/**
 * Slim read-only full-range overview indicator directly beneath the Vernier tape.
 */
@Composable
fun DarkroomRangeTrack(
    axis: Control,
    stops: List<Double>,
    value: Double,
    modifier: Modifier = Modifier,
) {
    val low = min(-axis.limit, value)
    val high = max(axis.limit, value)
    val span = (high - low).coerceAtLeast(1e-8)

    Row(
        modifier = modifier.fillMaxWidth().height(RangeHeight),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = axis.shortLabel(low, unit = false),
            fontSize = 9.sp,
            fontFamily = FontFamily.Monospace,
            color = FcColors.Silver.copy(alpha = 0.68f),
            modifier = Modifier.width(30.dp),
        )

        Canvas(
            modifier = Modifier
                .weight(1f)
                .height(RangeHeight),
        ) {
            val midY = size.height * 0.5f
            fun pos(v: Double): Float = (((v - low) / span).coerceIn(0.0, 1.0) * size.width).toFloat()

            drawLine(
                color = Color.White.copy(alpha = 0.18f),
                start = Offset(0f, midY),
                end = Offset(size.width, midY),
                strokeWidth = 1.dp.toPx(),
            )

            if (low <= 0.0 && high >= 0.0) {
                val zx = pos(0.0)
                drawLine(
                    color = Color.White.copy(alpha = 0.42f),
                    start = Offset(zx, midY - 3.dp.toPx()),
                    end = Offset(zx, midY + 3.dp.toPx()),
                    strokeWidth = 1.dp.toPx(),
                )
            }

            val winStart = pos(stops.first())
            val winEnd = pos(stops.last())
            drawRoundRect(
                color = Color.White.copy(alpha = 0.22f),
                topLeft = Offset(winStart, midY - 2.dp.toPx()),
                size = Size(max(4.dp.toPx(), winEnd - winStart), 4.dp.toPx()),
                cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx()),
            )

            val mx = pos(value)
            drawRoundRect(
                color = FcColors.Marker,
                topLeft = Offset(mx - 1.25.dp.toPx(), midY - 4.5.dp.toPx()),
                size = Size(2.5.dp.toPx(), 9.dp.toPx()),
                cornerRadius = CornerRadius(1.dp.toPx(), 1.dp.toPx()),
            )
        }

        Text(
            text = axis.shortLabel(high, unit = axis.ev),
            fontSize = 9.sp,
            fontFamily = FontFamily.Monospace,
            color = FcColors.Silver.copy(alpha = 0.68f),
            modifier = Modifier.padding(start = 6.dp),
        )
    }
}

/** Calibrated scale for camera EV compensation and Film Finish controls. */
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
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    var lastSnap by remember { mutableIntStateOf(Int.MIN_VALUE) }
    val span = (maxVal - minVal).coerceAtLeast(1e-5f)

    fun snap(raw: Float): Float {
        val clamped = raw.coerceIn(minVal, maxVal)
        return if (step > 0f) ((clamped / step).roundToInt() * step).coerceIn(minVal, maxVal) else clamped
    }

    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(28.dp)
            .pointerInput(minVal, maxVal, defaultVal, step) {
                detectTapGestures(
                    onDoubleTap = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onChange(defaultVal)
                    },
                    onTap = { pt ->
                        val f = (pt.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                        val v = snap(minVal + f * span)
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onChange(v)
                    },
                )
            }
            .pointerInput(minVal, maxVal, step) {
                detectHorizontalDragGestures(
                    onDragStart = { lastSnap = Int.MIN_VALUE },
                    onHorizontalDrag = { change, _ ->
                        val f = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                        val v = snap(minVal + f * span)
                        val idx = (v / step.coerceAtLeast(0.01f)).roundToInt()
                        if (idx != lastSnap) {
                            lastSnap = idx
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        }
                        onChange(v)
                    },
                )
            },
    ) {
        val midY = size.height * 0.56f
        val totalTicks = majorCount * minorPerMajor
        // Subtle base line
        drawLine(Color.White.copy(alpha = 0.16f), Offset(0f, midY), Offset(size.width, midY), 1.dp.toPx())

        for (i in 0..totalTicks) {
            val x = size.width * (i.toFloat() / totalTicks)
            val isMajor = (i % minorPerMajor) == 0
            val tickVal = minVal + (i.toFloat() / totalTicks) * span
            val isDefault = abs(tickVal - defaultVal) < span * 0.015f
            val h = when {
                isDefault -> 11.dp.toPx()
                isMajor -> 8.dp.toPx()
                else -> 4.dp.toPx()
            }
            drawLine(
                color = Color.White.copy(alpha = if (isDefault) 0.9f else if (isMajor) 0.55f else 0.25f),
                start = Offset(x, midY - h / 2f),
                end = Offset(x, midY + h / 2f),
                strokeWidth = if (isDefault) 1.5.dp.toPx() else 1.dp.toPx(),
            )
        }

        // Active fill from default tick to current value
        val defX = ((defaultVal - minVal) / span).coerceIn(0f, 1f) * size.width
        val curX = ((value - minVal) / span).coerceIn(0f, 1f) * size.width
        if (abs(curX - defX) > 1f) {
            drawLine(
                color = FcColors.Marker.copy(alpha = 0.7f),
                start = Offset(defX, midY),
                end = Offset(curX, midY),
                strokeWidth = 2.dp.toPx(),
            )
        }

        drawScaleIndex(curX, max(1.dp.toPx(), midY - 12.dp.toPx()), 20.dp.toPx())
    }
}

@Composable
fun FilterRingIcon(
    filter: LensFilter,
    seated: Boolean,
    size: Dp = 44.dp,
    modifier: Modifier = Modifier,
) {
    val glassColor = Color(0xFF000000.toInt() or filter.rgbHex)
    Canvas(modifier = modifier.size(size)) {
        val side = this.size.minDimension
        val bezel = (side * 0.11f).coerceIn(3f, 8f)
        val radius = side / 2f
        val innerRadius = radius - bezel

        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(glassColor.copy(alpha = 0.92f), glassColor.copy(alpha = 0.65f)),
                center = Offset(radius * 0.85f, radius * 0.85f),
                radius = innerRadius * 1.3f,
            ),
            radius = innerRadius,
        )

        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color.White.copy(alpha = 0.25f), Color.Transparent),
                start = Offset(bezel, bezel),
                end = Offset(side * 0.6f, side * 0.6f),
            ),
            radius = innerRadius,
        )

        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color(0xFF3A3A3E), Color(0xFF1C1C1F), Color(0xFF0F0F11)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = radius - bezel / 2f,
            style = Stroke(width = bezel),
        )

        if (seated) {
            drawCircle(
                color = FcColors.Marker,
                radius = radius - 1f,
                style = Stroke(width = 2.2f),
            )
        }
    }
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
    Canvas(modifier = modifier.background(Color(0xFF0D0D0F))) {
        val w = size.width
        val h = size.height
        val pad = 8f
        val plotW = (w - pad * 2).coerceAtLeast(1f)
        val plotH = (h - pad * 2).coerceAtLeast(1f)

        for (i in 0..4) {
            val y = pad + plotH * (i / 4f)
            drawLine(FcColors.Rule.copy(alpha = 0.35f), Offset(pad, y), Offset(w - pad, y), strokeWidth = 1f)
        }
        for (i in 0..6) {
            val x = pad + plotW * (i / 6f)
            drawLine(FcColors.Rule.copy(alpha = 0.25f), Offset(x, pad), Offset(x, h - pad), strokeWidth = 1f)
        }

        fun drawSeries(series: List<Double>, color: Color, stroke: Float, alpha: Float) {
            if (series.size < 2) return
            val path = Path()
            val span = (maxY - minY).coerceAtLeast(1e-6)
            for (i in series.indices) {
                val x = pad + plotW * (i.toFloat() / (series.size - 1))
                val normY = ((series[i] - minY) / span).coerceIn(0.0, 1.0)
                val y = pad + plotH * (1f - normY.toFloat())
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, color = color.copy(alpha = alpha), style = Stroke(width = stroke))
        }

        baselineCurves?.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { FcColors.Silver }, stroke = 1.5f, alpha = 0.28f)
        }
        curves.forEachIndexed { idx, s ->
            drawSeries(s, colors.getOrElse(idx) { FcColors.CurveAmber }, stroke = 2.6f, alpha = 0.95f)
        }

        if (highlightIndex != null && curves.isNotEmpty() && curves[0].size > 1) {
            val n = curves[0].size
            val clamped = highlightIndex.coerceIn(0, n - 1)
            val x = pad + plotW * (clamped.toFloat() / (n - 1))
            drawLine(FcColors.Marker.copy(alpha = 0.7f), Offset(x, pad), Offset(x, h - pad), strokeWidth = 1.5f)
        }
    }
}
