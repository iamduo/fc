package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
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
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.LensFilter
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Film Computer signature three-blade slanted mark (`///`), ported directly from
 * native/iPad/Sources/Studio.swift (`Mark`: 30×18 aspect, two white blades + one orange blade).
 */
@Composable
fun FilmComputerMark(size: Dp = 18.dp, modifier: Modifier = Modifier) {
    val width = size * (30f / 18f)
    Canvas(modifier = modifier.size(width = width, height = size)) {
        val sx = this.size.width / 30f
        val sy = this.size.height / 18f
        for (i in 0 until 3) {
            val x = i * 8f * sx
            val blade = Path().apply {
                moveTo(x, 18f * sy)
                lineTo(x + 8f * sx, 0f)
                lineTo(x + 13.5f * sx, 0f)
                lineTo(x + 5.5f * sx, 18f * sy)
                close()
            }
            drawPath(blade, if (i == 2) FcColors.Marker else FcColors.Ink)
        }
    }
}

/**
 * Minimal rangefinder shutter mark for the Library header: fine circular bezel + orange release dot.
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
                .background(if (selected) FcColors.Marker else FcColors.Rule),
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

/**
 * Exact Film Computer calibrated ruler (41 ticks + fading edge extensions + orange diamond ◆),
 * ported directly from native/iPad/Sources/Scale.swift.
 */
@Composable
fun DarkroomRuler(
    axis: Control,
    stops: List<Double>,
    value: Double,
    onPreview: (Double) -> Unit,
    onCommit: (Double) -> Unit,
    onStep: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    var lastHapticTick by remember { mutableIntStateOf(Int.MIN_VALUE) }
    val lowDomain = min(-axis.limit, value)
    val highDomain = max(axis.limit, value)
    val hasMoreLeft = stops.first() > lowDomain + 1e-8
    val hasMoreRight = stops.last() < highDomain - 1e-8

    fun stopPosition(v: Double): Float {
        val i = stops.indexOfFirst { it >= v }
        if (i < 0) return 1f
        if (i == 0) return 0f
        val frac = (v - stops[i - 1]) / (stops[i] - stops[i - 1]).coerceAtLeast(1e-9)
        return ((i - 1 + frac) / (stops.size - 1)).toFloat().coerceIn(0f, 1f)
    }

    fun valueAtFraction(f: Float): Double {
        val x = f.coerceIn(0f, 1f) * (stops.size - 1)
        val idx = min(x.toInt(), stops.size - 2)
        val raw = stops[idx] + (stops[idx + 1] - stops[idx]) * (x - idx)
        return axis.bounded(raw, value)
    }

    val canDec = abs(axis.bounded(value - axis.step, value) - value) > 1e-5
    val canInc = abs(axis.bounded(value + axis.step, value) - value) > 1e-5

    Column(modifier = modifier.fillMaxWidth()) {
        Box(modifier = Modifier.fillMaxWidth().height(34.dp)) {
            Canvas(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(34.dp)
                    .pointerInput(axis, stops) {
                        detectTapGestures { pt ->
                            val left = size.width * 0.10f
                            val travel = (size.width - left * 2f).coerceAtLeast(1f)
                            val v = valueAtFraction((pt.x - left) / travel)
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onCommit(v)
                        }
                    }
                    .pointerInput(axis, stops) {
                        var live = value
                        detectHorizontalDragGestures(
                            onDragStart = { lastHapticTick = Int.MIN_VALUE },
                            onHorizontalDrag = { change, _ ->
                                val left = size.width * 0.10f
                                val travel = (size.width - left * 2f).coerceAtLeast(1f)
                                val frac = ((change.position.x - left) / travel).coerceIn(0f, 1f)
                                live = valueAtFraction(frac)
                                val tick = (frac * 20f).roundToInt()
                                if (tick != lastHapticTick) {
                                    lastHapticTick = tick
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                }
                                onPreview(live)
                            },
                            onDragEnd = { onCommit(live) },
                        )
                    },
            ) {
                val left = size.width * 0.10f
                val travel = (size.width - left * 2f).coerceAtLeast(1f)
                val minor = travel / 40f
                val topY = 10.dp.toPx()

                // Fading continuation ticks outside the 5-stop window
                if (hasMoreLeft) {
                    for (j in 1..2) {
                        val cx = left - j * minor * 2f
                        if (cx > 26.dp.toPx()) {
                            drawRect(
                                color = Color.White.copy(alpha = if (j == 1) 0.34f else 0.16f),
                                topLeft = Offset(cx - 0.5f, topY),
                                size = Size(1.dp.toPx(), 5.5.dp.toPx()),
                            )
                        }
                    }
                }
                if (hasMoreRight) {
                    for (j in 1..2) {
                        val cx = left + travel + j * minor * 2f
                        if (cx < size.width - 26.dp.toPx()) {
                            drawRect(
                                color = Color.White.copy(alpha = if (j == 1) 0.34f else 0.16f),
                                topLeft = Offset(cx - 0.5f, topY),
                                size = Size(1.dp.toPx(), 5.5.dp.toPx()),
                            )
                        }
                    }
                }

                // 41 precision ticks
                for (i in 0..40) {
                    val x = left + travel * (i / 40f)
                    val major = (i % 10) == 0
                    val mid = (i % 5) == 0
                    val endStop = (i == 0 && !hasMoreLeft) || (i == 40 && !hasMoreRight)
                    val tickH = when {
                        major -> 12.dp.toPx()
                        mid -> 8.dp.toPx()
                        else -> 4.5.dp.toPx()
                    }
                    val tickW = if (endStop) 2.dp.toPx() else 1.dp.toPx()
                    drawRect(
                        color = Color.White.copy(alpha = if (major) 0.92f else 0.42f),
                        topLeft = Offset(x - tickW / 2f, topY),
                        size = Size(tickW, tickH),
                    )
                }

                // Signature orange diamond marker ◆
                val px = left + travel * stopPosition(value)
                val dw = 4.5.dp.toPx()
                val dh = 16.dp.toPx()
                val diamond = Path().apply {
                    moveTo(px, 2.dp.toPx())
                    lineTo(px + dw, 2.dp.toPx() + dh * 0.5f)
                    lineTo(px, 2.dp.toPx() + dh)
                    lineTo(px - dw, 2.dp.toPx() + dh * 0.5f)
                    close()
                }
                drawPath(diamond, FcColors.Marker)
            }

            // Subtle chevron step buttons overlaid at left/right edges
            Box(
                modifier = Modifier
                    .align(Alignment.CenterStart)
                    .size(width = 30.dp, height = 34.dp)
                    .clickable(enabled = canDec) {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onStep(-1)
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Default.ChevronLeft,
                    contentDescription = "Step down",
                    tint = if (canDec) FcColors.Silver else FcColors.Silver.copy(alpha = 0.22f),
                    modifier = Modifier.size(16.dp),
                )
            }
            Box(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .size(width = 30.dp, height = 34.dp)
                    .clickable(enabled = canInc) {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onStep(1)
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Default.ChevronRight,
                    contentDescription = "Step up",
                    tint = if (canInc) FcColors.Silver else FcColors.Silver.copy(alpha = 0.22f),
                    modifier = Modifier.size(16.dp),
                )
            }
        }

        // Five monospace stop readouts directly beneath major ticks
        Row(modifier = Modifier.fillMaxWidth()) {
            stops.forEach { stop ->
                val active = abs(stop - value) < 0.005
                Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Text(
                        text = axis.label(stop),
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) FcColors.Marker else FcColors.SilverDim,
                    )
                }
            }
        }
    }
}

/**
 * Full-range rail directly below the calibrated ruler (ported from Scale.swift rangeTrack).
 * Shows the entire domain, the active 5-crop window bracket, and allows jumping anywhere.
 */
@Composable
fun DarkroomRangeTrack(
    axis: Control,
    stops: List<Double>,
    value: Double,
    onPreview: (Double) -> Unit,
    onCommit: (Double) -> Unit,
    modifier: Modifier = Modifier,
) {
    val low = min(-axis.limit, value)
    val high = max(axis.limit, value)
    val span = (high - low).coerceAtLeast(1e-8)
    var scrubbing by remember { mutableStateOf(false) }

    Row(
        modifier = modifier.fillMaxWidth().height(22.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = axis.shortLabel(low, unit = false),
            fontSize = 9.sp,
            fontFamily = FontFamily.Monospace,
            color = FcColors.SilverDim,
            modifier = Modifier.width(30.dp),
        )

        Canvas(
            modifier = Modifier
                .weight(1f)
                .height(22.dp)
                .pointerInput(axis, low, high) {
                    detectTapGestures { pt ->
                        val f = (pt.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                        onCommit(axis.bounded(low + f * span, value))
                    }
                }
                .pointerInput(axis, low, high) {
                    var live = value
                    detectHorizontalDragGestures(
                        onDragStart = { scrubbing = true },
                        onHorizontalDrag = { change, _ ->
                            val f = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            live = axis.bounded(low + f * span, value)
                            onPreview(live)
                        },
                        onDragEnd = {
                            scrubbing = false
                            onCommit(live)
                        },
                        onDragCancel = { scrubbing = false },
                    )
                },
        ) {
            val midY = size.height * 0.5f
            fun pos(v: Double): Float = (((v - low) / span).coerceIn(0.0, 1.0) * size.width).toFloat()

            // Base hairline rail
            drawLine(
                color = Color.White.copy(alpha = if (scrubbing) 0.32f else 0.18f),
                start = Offset(0f, midY),
                end = Offset(size.width, midY),
                strokeWidth = 1.dp.toPx(),
            )

            // Stop ticks + taller zero tick
            val count = (axis.limit / axis.step).roundToInt()
            for (i in -count..count) {
                val x = pos(axis.round2(i * axis.step))
                val tickH = if (i == 0) 9.dp.toPx() else 4.dp.toPx()
                drawLine(
                    color = Color.White.copy(alpha = if (i == 0) 0.55f else 0.25f),
                    start = Offset(x, midY - tickH / 2f),
                    end = Offset(x, midY + tickH / 2f),
                    strokeWidth = 1.dp.toPx(),
                )
            }

            // Highlighted bracket representing the visible 5-crop window
            val winStart = pos(stops.first())
            val winEnd = pos(stops.last())
            drawLine(
                color = FcColors.Marker.copy(alpha = 0.55f),
                start = Offset(winStart, midY),
                end = Offset(winEnd, midY),
                strokeWidth = 2.5.dp.toPx(),
            )

            // Current value dot
            drawCircle(
                color = FcColors.Marker,
                radius = if (scrubbing) 4.5.dp.toPx() else 3.5.dp.toPx(),
                center = Offset(pos(value), midY),
            )
        }

        Text(
            text = axis.shortLabel(high, unit = axis.ev),
            fontSize = 9.sp,
            fontFamily = FontFamily.Monospace,
            color = FcColors.SilverDim,
            modifier = Modifier.padding(start = 6.dp),
        )
    }
}

/**
 * Calibrated precision hairline scale with ticks + center default tick + orange diamond ◆.
 * Replaces generic Material sliders in Camera EV compensation and Film Finish controls.
 */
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

        // Signature orange diamond pointer ◆
        val dw = 4.dp.toPx()
        val dh = 13.dp.toPx()
        val top = midY - dh * 0.55f
        val diamond = Path().apply {
            moveTo(curX, top)
            lineTo(curX + dw, top + dh * 0.5f)
            lineTo(curX, top + dh)
            lineTo(curX - dw, top + dh * 0.5f)
            close()
        }
        drawPath(diamond, FcColors.Marker)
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
