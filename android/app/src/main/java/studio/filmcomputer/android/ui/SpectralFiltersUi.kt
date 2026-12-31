package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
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
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Description
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import studio.filmcomputer.android.core.BWContrastFilter
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.Stock
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

private val KNURL_COS_72 = FloatArray(72) { i -> cos((i.toDouble() / 72.0) * PI * 2.0).toFloat() }
private val KNURL_SIN_72 = FloatArray(72) { i -> sin((i.toDouble() / 72.0) * PI * 2.0).toFloat() }

/**
 * Physical optical craft machined filter ring:
 * - Satin black anodized aluminum barrel with conic anisotropic sheen
 * - 72 radial micro-knurling ticks along outer shoulder
 * - Outer machined chamfer catchlight + stepped inner retaining groove
 * - Multi-coated optical glass with edge-thickness absorption & dual-layer
 *   anti-reflective curved meniscus specular highlight (cool cyan/white top-left
 *   glint + soft lower-right internal bounce), cleared when seated on the bayonet
 * - Colored glass-edge refraction lip
 * - Physical drop shadow when loose or lifting (ring-only when seated!)
 * - Recessed 12-o'clock engraved alignment tick glowing Rebate Gold when seated
 */
@Composable
fun MachinedFilterRing(
    filter: LensFilter?,
    seated: Boolean,
    size: Dp = 44.dp,
    lifting: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val glassColor = filter?.let { Color(0xFF000000.toInt() or it.rgbHex) }
    val signal = palette.wellSignal

    Canvas(modifier = modifier.size(size)) {
        val side = this.size.minDimension
        val bezel = (side * 0.145f).coerceIn(3.4f, 9.5f)
        val radius = side / 2f
        val innerRadius = (radius - bezel).coerceAtLeast(2f)
        val midRadius = (radius + innerRadius) / 2f
        val center = Offset(this.size.width / 2f, this.size.height / 2f)

        // Physical cast drop shadow (ring-only when seated so live aperture photo stays unobstructed)
        val shadowOffsetY = if (lifting) 3.5.dp.toPx() else 1.2.dp.toPx()
        val shadowAlpha = if (lifting) 0.42f else 0.28f
        if (seated) {
            drawCircle(
                color = Color.Black.copy(alpha = shadowAlpha),
                radius = midRadius + 0.8f,
                center = center + Offset(0f, shadowOffsetY),
                style = Stroke(width = bezel + if (lifting) 3.dp.toPx() else 1.5.dp.toPx()),
            )
        } else {
            drawCircle(
                brush = Brush.radialGradient(
                    0.72f to Color.Black.copy(alpha = shadowAlpha),
                    1.0f to Color.Transparent,
                    center = center + Offset(0f, shadowOffsetY),
                    radius = radius + if (lifting) 5.dp.toPx() else 2.2.dp.toPx(),
                ),
                radius = radius + if (lifting) 5.dp.toPx() else 2.2.dp.toPx(),
                center = center + Offset(0f, shadowOffsetY),
            )
        }

        // Backlit multi-coated optical glass (cleared when seated on the bayonet!)
        if (!seated) {
            val glassClip = Path().apply {
                addOval(Rect(center.x - innerRadius, center.y - innerRadius, center.x + innerRadius, center.y + innerRadius))
            }
            clipPath(glassClip) {
                if (glassColor != null) {
                    drawCircle(color = glassColor.copy(alpha = 0.88f), radius = innerRadius, center = center)
                    // Edge-thickness optical absorption radial gradient
                    drawCircle(
                        brush = Brush.radialGradient(
                            0.0f to Color.Transparent,
                            0.64f to Color.Black.copy(alpha = 0.07f),
                            1.0f to Color.Black.copy(alpha = 0.36f),
                            center = center,
                            radius = innerRadius,
                        ),
                        radius = innerRadius,
                        center = center,
                    )
                    // Subtle diagonal depth sheen
                    drawCircle(
                        brush = Brush.linearGradient(
                            colors = listOf(
                                Color.White.copy(alpha = 0.14f),
                                Color.Transparent,
                                Color.Black.copy(alpha = 0.18f),
                            ),
                            start = Offset(center.x - innerRadius, center.y - innerRadius),
                            end = Offset(center.x + innerRadius, center.y + innerRadius),
                        ),
                        radius = innerRadius,
                        center = center,
                    )
                } else {
                    // Bare clear multi-coated glass element
                    drawCircle(
                        brush = Brush.radialGradient(
                            0.0f to Color(0x18FFFFFF),
                            0.75f to Color(0x0AFFFFFF),
                            1.0f to Color(0x38000000),
                            center = center,
                            radius = innerRadius,
                        ),
                        radius = innerRadius,
                        center = center,
                    )
                }

                // Dual-layer curved anti-reflective meniscus specular highlight (top-left cool cyan/white glint)
                withTransform({
                    translate(left = center.x - innerRadius * 0.18f, top = center.y - innerRadius * 0.28f)
                    rotate(degrees = -28f, pivot = Offset.Zero)
                }) {
                    drawOval(
                        brush = Brush.verticalGradient(
                            0.0f to Color(0x78E4F8FF),
                            0.45f to Color(0x28FFFFFF),
                            1.0f to Color.Transparent,
                            startY = -innerRadius * 0.38f,
                            endY = innerRadius * 0.36f,
                        ),
                        topLeft = Offset(-innerRadius * 0.78f, -innerRadius * 0.36f),
                        size = Size(innerRadius * 1.56f, innerRadius * 0.72f),
                    )
                }
                // Secondary crisp inner anti-reflective crescent
                withTransform({
                    translate(left = center.x - innerRadius * 0.26f, top = center.y - innerRadius * 0.42f)
                    rotate(degrees = -28f, pivot = Offset.Zero)
                }) {
                    drawOval(
                        color = Color.White.copy(alpha = if (glassColor != null) 0.26f else 0.16f),
                        topLeft = Offset(-innerRadius * 0.44f, -innerRadius * 0.13f),
                        size = Size(innerRadius * 0.88f, innerRadius * 0.26f),
                    )
                }

                // Whisper-soft lower-right internal bounce
                drawCircle(
                    brush = Brush.radialGradient(
                        0.0f to Color.White.copy(alpha = if (glassColor != null) 0.24f else 0.14f),
                        1.0f to Color.Transparent,
                        center = Offset(center.x + innerRadius * 0.42f, center.y + innerRadius * 0.42f),
                        radius = innerRadius * 0.56f,
                    ),
                    radius = innerRadius,
                    center = center,
                )

                drawCircle(
                    Color.Black.copy(alpha = 0.34f),
                    radius = innerRadius,
                    center = center,
                    style = Stroke(width = 1f),
                )
            }
        }

        // Satin black anodized aluminum barrel: base linear + conic anisotropic sheen
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color(0xFF3E3E44), Color(0xFF1D1D21), Color(0xFF0C0C0F)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = midRadius,
            center = center,
            style = Stroke(width = bezel),
        )
        drawCircle(
            brush = Brush.sweepGradient(
                0.00f to Color.White.copy(alpha = 0.10f),
                0.18f to Color.Transparent,
                0.36f to Color.Black.copy(alpha = 0.32f),
                0.55f to Color.White.copy(alpha = 0.14f),
                0.76f to Color.Black.copy(alpha = 0.28f),
                0.92f to Color.White.copy(alpha = 0.08f),
                1.00f to Color.White.copy(alpha = 0.10f),
                center = center,
            ),
            radius = midRadius,
            center = center,
            style = Stroke(width = bezel),
        )

        // 72 radial micro-knurling ticks along outer anodized shoulder (step 2 on compact rings)
        val step = if (side >= 70f) 1 else 2
        val kIn = midRadius + bezel * 0.02f
        val kOut = radius - 0.7f
        var idx = 0
        var tickNum = 0
        while (idx < 72) {
            val ca = KNURL_COS_72[idx]
            val sa = KNURL_SIN_72[idx]
            drawLine(
                color = if (tickNum % 2 == 0) Color.Black.copy(alpha = 0.50f) else Color.White.copy(alpha = 0.12f),
                start = Offset(center.x + ca * kIn, center.y + sa * kIn),
                end = Offset(center.x + ca * kOut, center.y + sa * kOut),
                strokeWidth = 0.8f,
            )
            idx += step
            tickNum++
        }

        // Outer machined chamfer catchlight
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color.White.copy(alpha = 0.36f), Color.White.copy(alpha = 0.09f), Color.White.copy(alpha = 0.03f)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = radius - 0.5f,
            center = center,
            style = Stroke(width = 0.9.dp.toPx()),
        )

        // Stepped inner retaining groove + colored glass-edge refraction lip
        drawCircle(
            color = Color.Black.copy(alpha = 0.76f),
            radius = innerRadius + bezel * 0.24f,
            center = center,
            style = Stroke(width = 1.dp.toPx()),
        )
        if (glassColor != null) {
            drawCircle(
                color = glassColor.copy(alpha = if (seated) 0.72f else 0.48f),
                radius = innerRadius + 0.5f,
                center = center,
                style = Stroke(width = 1.1.dp.toPx()),
            )
        } else {
            drawCircle(
                color = Color.White.copy(alpha = 0.16f),
                radius = innerRadius + 0.5f,
                center = center,
                style = Stroke(width = 0.8.dp.toPx()),
            )
        }

        // Recessed 12-o'clock engraved alignment tick (glows crisp Rebate Gold with soft halo when seated!)
        val tickW = max(2.2f, side * 0.036f)
        val tickH = max(3.5f, bezel * 0.56f)
        val tickTopLeft = Offset(center.x - tickW / 2f, center.y - radius + bezel * 0.20f)
        if (seated) {
            drawCircle(
                brush = Brush.radialGradient(
                    0.0f to signal.copy(alpha = 0.58f),
                    1.0f to Color.Transparent,
                    center = Offset(center.x, tickTopLeft.y + tickH / 2f),
                    radius = max(tickH * 1.4f, 6.dp.toPx()),
                ),
                radius = max(tickH * 1.4f, 6.dp.toPx()),
                center = Offset(center.x, tickTopLeft.y + tickH / 2f),
            )
        }
        drawRoundRect(
            color = if (seated) signal else Color.White.copy(alpha = if (lifting) 0.94f else 0.74f),
            topLeft = tickTopLeft,
            size = Size(tickW, tickH),
            cornerRadius = CornerRadius(tickW / 2f, tickW / 2f),
        )
    }
}

/**
 * Interactive anodized Lens Bayonet + animated spring bayonet filter mount.
 * Tap OR drag any of the 7 glass filter rings onto the machined barrel; the ring lifts,
 * scales from well size -> 82 dp, twists -28° -> 0°, and seats cleanly around the
 * unobstructed circular proof aperture.
 */
@Composable
fun SpectralFiltersMount(
    mounted: LensFilter?,
    proofBitmap: Bitmap?,
    onSelect: (LensFilter?) -> Unit,
    onOpenDataSheet: ((LensFilter) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val filters = LensFilter.entries
    var draggedFilter by remember { mutableStateOf<LensFilter?>(null) }
    var dragPosPx by remember { mutableStateOf(Offset.Zero) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(176.dp),
    ) {
        val totalWidthPx = with(density) { maxWidth.toPx() }
        val pitchPx = totalWidthPx / filters.size
        val wellSizeDp = with(density) { (pitchPx - 4.dp.toPx()).toDp() }.coerceIn(34.dp, 42.dp)
        val barrelCenterPx = Offset(with(density) { 46.dp.toPx() }, with(density) { 46.dp.toPx() })
        val wellCenterYPx = with(density) { 128.dp.toPx() }
        val mountRadiusPx = with(density) { 56.dp.toPx() }

        val targeted = draggedFilter != null && hypot(
            dragPosPx.x - barrelCenterPx.x,
            dragPosPx.y - barrelCenterPx.y,
        ) < mountRadiusPx

        val displayFilter = draggedFilter ?: mounted

        // Top mount row: Machined Lens Bayonet + Telemetry
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(92.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(92.dp)
                    .clickable {
                        if (mounted != null) {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onSelect(null)
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Canvas(modifier = Modifier.size(90.dp)) {
                    val r = size.minDimension / 2f
                    val c = Offset(size.width / 2f, size.height / 2f)
                    if (palette.isLight) {
                        drawCircle(Color(0x28151517), radius = r + 1.dp.toPx(), center = c, style = Stroke(1.2.dp.toPx()))
                    }
                    drawCircle(
                        brush = Brush.linearGradient(
                            colors = listOf(Color(0xFF242429), Color(0xFF111114), Color(0xFF070709)),
                            start = Offset.Zero,
                            end = Offset(size.width, size.height),
                        ),
                        radius = r,
                        center = c,
                    )
                    // 3 concentric anti-reflection baffle grooves
                    drawCircle(Color.White.copy(0.08f), radius = r - 2.2.dp.toPx(), center = c, style = Stroke(0.7.dp.toPx()))
                    drawCircle(Color.White.copy(0.11f), radius = r - 5.0.dp.toPx(), center = c, style = Stroke(0.7.dp.toPx()))
                    drawCircle(Color.Black.copy(0.88f), radius = r - 7.6.dp.toPx(), center = c, style = Stroke(1.0.dp.toPx()))
                    // Engraved 12-o'clock bayonet dot
                    if (mounted == null) {
                        drawCircle(Color.White.copy(0.38f), radius = 1.5.dp.toPx(), center = Offset(c.x, c.y - r + 4.dp.toPx()))
                    }
                    // Outer chamfer lip
                    drawCircle(
                        brush = Brush.linearGradient(
                            colors = listOf(Color.White.copy(0.26f), Color.White.copy(0.07f), Color.White.copy(0.03f)),
                            start = Offset.Zero,
                            end = Offset(size.width, size.height),
                        ),
                        radius = r - 0.5f,
                        center = c,
                        style = Stroke(0.9.dp.toPx()),
                    )
                    if (targeted) {
                        drawCircle(palette.wellSignal, radius = r - 1f, center = c, style = Stroke(2.dp.toPx()))
                    }
                }

                // Unobstructed live circular proof opening inside bayonet
                Box(
                    modifier = Modifier
                        .size(70.dp)
                        .clip(CircleShape)
                        .background(Color(0xFF0A0A0C)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (proofBitmap != null) {
                        Image(
                            bitmap = proofBitmap.asImageBitmap(),
                            contentDescription = "Lens aperture preview",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            drawCircle(
                                brush = Brush.radialGradient(
                                    colors = listOf(Color(0xFF21242B), Color(0xFF0A0B0E)),
                                ),
                            )
                        }
                    }
                }
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        text = displayFilter?.let { "FC-OPT-${it.code}" } ?: "LENS BAYONET",
                        fontSize = 9.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 1.1.sp,
                        color = palette.ink2,
                    )
                    if (onOpenDataSheet != null) {
                        IconButton(
                            onClick = { onOpenDataSheet(displayFilter ?: LensFilter.WARM) },
                            modifier = Modifier.size(28.dp),
                        ) {
                            Icon(Icons.Default.Description, "Filter data sheet", tint = palette.ink2, modifier = Modifier.size(15.dp))
                        }
                    }
                }
                Text(
                    text = displayFilter?.let { "${it.code}  ${it.label}" } ?: "Bare lens",
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = (-0.25).sp,
                    color = palette.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (displayFilter != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            "${displayFilter.mired} · ${displayFilter.compensation}",
                            fontSize = 10.5.sp,
                            fontFamily = FontFamily.Monospace,
                            color = palette.ink2,
                            maxLines = 1,
                        )
                        if (draggedFilter == null && mounted != null) {
                            Text(
                                "REMOVE",
                                fontSize = 9.5.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.SemiBold,
                                letterSpacing = 0.8.sp,
                                color = palette.signal,
                                modifier = Modifier
                                    .clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        onSelect(null)
                                    }
                                    .padding(vertical = 2.dp),
                            )
                        }
                    }
                } else {
                    Text(
                        "Tap or drag any ring onto bayonet",
                        fontSize = 11.sp,
                        color = palette.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        // Bottom recessed wells (tap OR drag onto barrel)
        filters.forEachIndexed { idx, lf ->
            val on = mounted == lf
            val slotX = (idx + 0.5f) * pitchPx

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier
                    .width(with(density) { pitchPx.toDp() })
                    .offset { IntOffset((idx * pitchPx).roundToInt(), with(density) { 106.dp.toPx() }.roundToInt()) }
                    .clickable {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onSelect(if (on) null else lf)
                    }
                    .pointerInput(lf, mounted) {
                        if (on) return@pointerInput
                        detectDragGestures(
                            onDragStart = { local ->
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                draggedFilter = lf
                                dragPosPx = Offset(idx * pitchPx + local.x, with(density) { 106.dp.toPx() } + local.y)
                            },
                            onDrag = { change, dragAmount ->
                                change.consume()
                                dragPosPx += dragAmount
                            },
                            onDragEnd = {
                                val hit = hypot(dragPosPx.x - barrelCenterPx.x, dragPosPx.y - barrelCenterPx.y) < mountRadiusPx
                                draggedFilter = null
                                if (hit) {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    onSelect(lf)
                                }
                            },
                            onDragCancel = { draggedFilter = null },
                        )
                    },
            ) {
                Box(
                    modifier = Modifier.size(wellSizeDp),
                    contentAlignment = Alignment.Center,
                ) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val r = size.minDimension / 2f
                        drawCircle(
                            brush = Brush.linearGradient(
                                colors = if (palette.isLight) {
                                    listOf(Color(0xFFD6D3C9), Color(0xFFE7E4DC))
                                } else {
                                    listOf(Color(0xFF060608), Color(0xFF141418))
                                },
                                start = Offset.Zero,
                                end = Offset(size.width, size.height),
                            ),
                            radius = r,
                        )
                        drawCircle(
                            color = if (on) palette.signal.copy(0.85f) else palette.lineStrong,
                            radius = r - 0.5f,
                            style = Stroke(if (on) 1.3.dp.toPx() else 0.8.dp.toPx()),
                        )
                    }
                    if (on) {
                        Icon(Icons.Default.Check, null, tint = palette.signal, modifier = Modifier.size(14.dp))
                    }
                }
                Spacer(Modifier.height(5.dp))
                Text(
                    lf.code,
                    fontSize = 9.5.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (on) palette.signal else palette.ink2,
                )
            }

            // Animated spring bayonet filter ring!
            val lifting = draggedFilter == lf
            val targetX = if (lifting) dragPosPx.x else if (on) barrelCenterPx.x else slotX
            val targetY = if (lifting) dragPosPx.y else if (on) barrelCenterPx.y else wellCenterYPx
            val targetSize = if (on && !lifting) 82.dp else if (lifting) 56.dp else wellSizeDp
            val targetRot = if (on && !lifting) 0f else -28f

            val springSpec = spring<Float>(dampingRatio = 0.72f, stiffness = 260f)
            val animX by animateFloatAsState(targetX, if (lifting) tween(1) else springSpec, label = "fx_${lf.code}")
            val animY by animateFloatAsState(targetY, if (lifting) tween(1) else springSpec, label = "fy_${lf.code}")
            val animSize by animateDpAsState(
                targetSize,
                if (lifting) tween(90) else spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessLow),
                label = "fs_${lf.code}",
            )
            val animRot by animateFloatAsState(targetRot, springSpec, label = "fr_${lf.code}")

            val halfSizePx = with(density) { (animSize / 2).toPx() }
            Box(
                modifier = Modifier
                    .zIndex(if (lifting) 3f else if (on) 2f else 1f)
                    .offset { IntOffset((animX - halfSizePx).roundToInt(), (animY - halfSizePx).roundToInt()) }
                    .graphicsLayer { rotationZ = animRot },
            ) {
                MachinedFilterRing(
                    filter = lf,
                    seated = on && !lifting,
                    size = animSize,
                    lifting = lifting,
                )
            }
        }
    }
}

/**
 * Sleek inline horizontal bay of miniature live-rendered knurled anodized `MachinedFilterRing`
 * wells (`Bare`, `81A`, `81C`, `85B`, `80A`) right inside the Develop rail + 1-tap `BAYONET LAB ↗`
 * button opening the full interactive Bayonet + Datasheet sheet.
 */
@Composable
fun OpticalFilterBayInline(
    mounted: LensFilter?,
    onSelect: (LensFilter?) -> Unit,
    onOpenBayonetLab: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val featured = remember(mounted) {
        val base = listOf<LensFilter?>(null, LensFilter.WARM_LIGHT, LensFilter.WARM, LensFilter.AMBER, LensFilter.BLUE)
        if (mounted != null && mounted !in base) {
            listOf(null, LensFilter.WARM_LIGHT, mounted, LensFilter.AMBER, LensFilter.BLUE)
        } else {
            base
        }
    }

    Column(modifier = modifier.fillMaxWidth()) {
        OpticalSectionHeader(
            index = "03",
            title = "Optical glass filters",
            trailing = "BAYONET LAB ↗",
            onTrailingClick = onOpenBayonetLab,
        )
        Spacer(Modifier.height(7.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            featured.forEach { flt ->
                val active = mounted == flt
                val shape = RoundedCornerShape(7.dp)
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(shape)
                        .background(if (active) palette.elev else palette.surface)
                        .border(
                            width = if (active) 1.2.dp else 1.dp,
                            color = if (active) palette.invBg else palette.line,
                            shape = shape,
                        )
                        .clickable(role = Role.Button) {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onSelect(if (active && flt != null) null else flt)
                        }
                        .padding(vertical = 6.dp, horizontal = 2.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Box(contentAlignment = Alignment.TopCenter) {
                        MachinedFilterRing(
                            filter = flt,
                            seated = false,
                            size = 30.dp,
                        )
                        if (active && flt != null) {
                            Box(
                                modifier = Modifier
                                    .padding(top = 1.dp)
                                    .size(width = 2.5.dp, height = 5.dp)
                                    .clip(RoundedCornerShape(1.dp))
                                    .background(palette.wellSignal),
                            )
                        }
                    }
                    Text(
                        text = flt?.code ?: "Bare",
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                        letterSpacing = 0.5.sp,
                        color = if (active) palette.ink else palette.ink2,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * Inline 5-slot B&W Wratten optical contrast filter bay (`Bare`, `#8 Y`, `#21 O`, `#25 R`, `#11 G`)
 * modeled as 81-band pre-emulsion spectral absorption glass.
 */
@Composable
fun BWWrattenBayInline(
    mounted: BWContrastFilter?,
    onSelect: (BWContrastFilter?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val haptic = LocalHapticFeedback.current
    val items: List<BWContrastFilter?> = listOf(null) + BWContrastFilter.entries

    Column(modifier = modifier.fillMaxWidth()) {
        OpticalSectionHeader(
            index = "03",
            title = "B&W contrast glass",
            trailing = mounted?.title?.uppercase() ?: "81λ WRATTEN",
            trailingAccent = mounted != null,
        )
        Spacer(Modifier.height(7.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            items.forEach { flt ->
                val active = mounted == flt
                val shape = RoundedCornerShape(7.dp)
                val glassTint = when (flt) {
                    null -> null
                    BWContrastFilter.W8 -> Color(0xFFEBC846)
                    BWContrastFilter.W21 -> Color(0xFFE8862D)
                    BWContrastFilter.W25 -> Color(0xFFD93F35)
                    BWContrastFilter.W11 -> Color(0xFF4CA86B)
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(shape)
                        .background(if (active) palette.elev else palette.surface)
                        .border(
                            width = if (active) 1.2.dp else 1.dp,
                            color = if (active) palette.invBg else palette.line,
                            shape = shape,
                        )
                        .clickable(role = Role.Button) {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            onSelect(if (active && flt != null) null else flt)
                        }
                        .padding(vertical = 6.dp, horizontal = 2.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Box(contentAlignment = Alignment.TopCenter) {
                        Canvas(modifier = Modifier.size(30.dp)) {
                            val r = size.minDimension / 2f
                            val bezel = r * 0.22f
                            val inner = r - bezel
                            val c = Offset(size.width / 2f, size.height / 2f)
                            // Optical glass
                            if (glassTint != null) {
                                drawCircle(glassTint.copy(alpha = 0.86f), inner, c)
                                drawCircle(
                                    Brush.radialGradient(
                                        0f to Color.White.copy(alpha = 0.25f),
                                        0.7f to Color.Transparent,
                                        1f to Color.Black.copy(alpha = 0.35f),
                                        center = c - Offset(inner * 0.25f, inner * 0.25f),
                                        radius = inner * 1.2f,
                                    ),
                                    inner,
                                    c,
                                )
                            } else {
                                drawCircle(Color(0x20FFFFFF), inner, c)
                            }
                            // Anodized aluminum ring
                            drawCircle(
                                Color(0xFF232327),
                                r - bezel * 0.5f,
                                c,
                                style = Stroke(width = bezel),
                            )
                            drawCircle(
                                Color.White.copy(alpha = 0.22f),
                                r - 0.8f,
                                c,
                                style = Stroke(width = 0.9f),
                            )
                        }
                        if (active && flt != null) {
                            Box(
                                modifier = Modifier
                                    .padding(top = 1.dp)
                                    .size(width = 2.5.dp, height = 5.dp)
                                    .clip(RoundedCornerShape(1.dp))
                                    .background(palette.wellSignal),
                            )
                        }
                    }
                    Text(
                        text = flt?.shortTitle ?: "Bare",
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                        letterSpacing = 0.4.sp,
                        color = if (active) palette.ink else palette.ink2,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

internal fun filterMiredValue(filter: LensFilter?): Int {
    if (filter == null) return 0
    return Regex("""[+\-−]?\d+""").find(filter.mired)?.value
        ?.replace('−', '-')
        ?.toIntOrNull() ?: 0
}

internal fun filterOutputKelvin(filter: LensFilter?, baseKelvin: Int = 5500): Int {
    val mired = filterMiredValue(filter)
    val baseMired = 1_000_000.0 / baseKelvin
    val outMired = (baseMired + mired).coerceAtLeast(80.0)
    return ((1_000_000.0 / outMired) / 10.0).roundToInt() * 10
}

/** Compute raw B (440 nm) / G (545 nm) / R (640 nm) emulsion channel EV attenuation from Wratten density table. */
internal fun filterChannelEvAttenuation(filter: LensFilter?, compensated: Boolean = false): Triple<Double, Double, Double> {
    if (filter == null) return Triple(0.0, 0.0, 0.0)
    fun dAt(idx: Int) = if (compensated) filter.compDensity(idx) else filter.density10nm[idx]
    val dBlue = dAt(4) // 440 nm
    val dGreen = (dAt(14) + dAt(15)) * 0.5 // 545 nm
    val dRed = dAt(24) // 640 nm
    val log2 = log10(2.0)
    return Triple(-dBlue / log2, -dGreen / log2, -dRed / log2)
}

/**
 * Live 3-Ray Optical Path Diagram (`D55 Incident -> Multi-Coated Glass -> B/G/R Emulsion`).
 */
@Composable
fun OpticalPathDiagram(
    filter: LensFilter?,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(8.dp)
    val outK = filterOutputKelvin(filter)
    val (evB, evG, evR) = remember(filter) { filterChannelEvAttenuation(filter, compensated = false) }
    val glassColor = filter?.let { Color(0xFF000000.toInt() or it.rgbHex) }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Color(0xFF111115))
            .border(1.dp, if (palette.isLight) palette.lineStrong else Color(0x1AFFFFFF), shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = "OPTICAL PATH · D55 → GLASS → EMULSION",
                fontSize = 8.5.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 1.0.sp,
                color = Color(0x99F3F2EE),
            )
            Text(
                text = "5500K → ${outK}K",
                fontSize = 8.5.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = palette.wellSignal,
            )
        }

        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(74.dp),
        ) {
            val w = size.width
            val h = size.height
            val glassX = w * 0.43f
            val glassW = (w * 0.065f).coerceIn(14.dp.toPx(), 24.dp.toPx())
            val emX = w * 0.84f
            val emW = 5.5.dp.toPx()
            val emGap = 8.5.dp.toPx()

            fun transAlpha(ev: Double) = (0.92f * Math.pow(2.0, ev * 0.55).toFloat()).coerceIn(0.22f, 0.96f)
            val rays = listOf(
                Triple(h * 0.22f, Color(0xFF5EBDFF), transAlpha(evB)),
                Triple(h * 0.50f, Color(0xFF74E7BF), transAlpha(evG)),
                Triple(h * 0.78f, Color(0xFFFF8A66), transAlpha(evR)),
            )

            // Incident rays -> optical glass -> attenuated rays -> emulsion layers
            rays.forEach { (y, col, postAlpha) ->
                drawLine(col.copy(alpha = 0.88f), Offset(8.dp.toPx(), y), Offset(glassX, y), strokeWidth = 2.dp.toPx())
                drawLine(col.copy(alpha = postAlpha), Offset(glassX + glassW, y), Offset(emX - 4.dp.toPx(), y), strokeWidth = 2.dp.toPx())
            }

            // Multi-coated optical glass slab
            drawRoundRect(
                color = glassColor?.copy(alpha = 0.42f) ?: Color.White.copy(alpha = 0.08f),
                topLeft = Offset(glassX, 6.dp.toPx()),
                size = Size(glassW, h - 12.dp.toPx()),
                cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx()),
            )
            drawRoundRect(
                color = glassColor?.copy(alpha = 0.92f) ?: Color.White.copy(alpha = 0.36f),
                topLeft = Offset(glassX, 6.dp.toPx()),
                size = Size(glassW, h - 12.dp.toPx()),
                cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx()),
                style = Stroke(width = 1.4.dp.toPx()),
            )

            // 3-layer silver-halide emulsion stack on right (B / G / R)
            listOf(Color(0xFF5EBDFF), Color(0xFF74E7BF), Color(0xFFFF8A66)).forEachIndexed { idx, col ->
                val x = emX + idx * emGap
                drawRect(col.copy(alpha = 0.26f), Offset(x, 8.dp.toPx()), Size(emW, h - 16.dp.toPx()))
                drawRect(col.copy(alpha = 0.90f), Offset(x, 8.dp.toPx()), Size(emW, h - 16.dp.toPx()), style = Stroke(1.dp.toPx()))
            }
        }
    }
}

/**
 * Full Optical Instrument v3 `FC-OPT` Filter Data Sheet content:
 * - Monumental filter code + Mired Shift / Filter Factor / Output Kelvin ledger
 * - Optional interactive `SpectralFiltersMount` bayonet right inside the datasheet
 * - Large interactive `%T / OD` transmittance plot overlaid with active stock RGB sensitivity
 *   curves + draggable `380–780 nm` wavelength probe crosshair
 * - Live 3-Ray `OpticalPathDiagram`
 * - Blue / Green / Red channel EV attenuation ledger
 */
@Composable
fun FilterDataSheetContent(
    initialFilter: LensFilter,
    mounted: LensFilter?,
    stock: Stock?,
    proofBitmap: Bitmap?,
    showBayonet: Boolean,
    onMount: (LensFilter?) -> Unit,
    onDismiss: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    var selected by remember(initialFilter) { mutableStateOf(initialFilter) }
    var compensated by remember { mutableStateOf(false) }
    var showDensity by remember { mutableStateOf(false) }
    var compareAll by remember { mutableStateOf(false) }
    var probeNm by remember { mutableFloatStateOf(450f) }

    fun sampleValue(lf: LensFilter, nm: Float): Double {
        val clamped = nm.coerceIn(400f, 700f)
        val fIdx = (clamped - 400f) / 10f
        val i0 = fIdx.toInt().coerceIn(0, 30)
        val i1 = (i0 + 1).coerceIn(0, 30)
        val frac = fIdx - i0
        fun at(i: Int) = when {
            showDensity && compensated -> lf.compDensity(i)
            showDensity -> lf.density10nm[i]
            compensated -> lf.compTransmittance(i)
            else -> lf.rawTransmittance(i)
        }
        return at(i0) * (1.0 - frac) + at(i1) * frac
    }

    val activeFilter = selected
    val probeVal = sampleValue(activeFilter, probeNm)
    val outKelvin = filterOutputKelvin(activeFilter)
    val (evB, evG, evR) = remember(activeFilter, compensated) {
        filterChannelEvAttenuation(activeFilter, compensated = compensated)
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // 01 / OPTICAL GLASS SPEC
        OpticalSectionHeader(
            index = "01",
            title = "Optical glass spec",
            trailing = "FC-OPT-${activeFilter.code}",
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = activeFilter.code,
                fontSize = 44.sp,
                fontWeight = FontWeight.Light,
                letterSpacing = (-1.6).sp,
                lineHeight = 44.sp,
                color = palette.ink,
            )
            Column(horizontalAlignment = Alignment.End) {
                Text(
                    text = activeFilter.label,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    color = palette.ink,
                )
                Text(
                    text = "${activeFilter.family.uppercase()} · ${activeFilter.mired.uppercase()}",
                    fontSize = 9.5.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.7.sp,
                    color = palette.ink2,
                )
            }
        }

        OpticalLedger(
            entries = listOf(
                OpticalLedgerEntry("Mired shift", activeFilter.mired.replace(" mired", "")),
                OpticalLedgerEntry("Filter factor", activeFilter.compensation),
                OpticalLedgerEntry("Out temp", "$outKelvin K", emphasized = true),
            ),
        )

        if (showBayonet) {
            HairlineDivider()
            SpectralFiltersMount(
                mounted = mounted,
                proofBitmap = proofBitmap,
                onSelect = { lf ->
                    if (lf != null) selected = lf
                    onMount(lf)
                },
                onOpenDataSheet = null,
            )
        } else {
            // Compact filter selector row
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                LensFilter.entries.forEach { lf ->
                    OpticalPill(
                        text = lf.code,
                        active = lf == selected,
                        onClick = { selected = lf },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }

        HairlineDivider()

        // 02 / SPECTRAL TRANSMITTANCE + Interactive 380–780 nm Probe Crosshair
        val probeReadout = if (showDensity) {
            String.format(Locale.US, "%d NM · D %.2f", probeNm.roundToInt(), probeVal)
        } else {
            String.format(Locale.US, "%d NM · %.0f%% T", probeNm.roundToInt(), probeVal)
        }
        OpticalSectionHeader(
            index = "02",
            title = "Spectral transmittance",
            trailing = probeReadout,
            trailingAccent = true,
        )

        val plotShape = RoundedCornerShape(8.dp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(plotShape)
                .background(palette.surface)
                .border(1.dp, palette.line, plotShape)
                .padding(horizontal = 10.dp, vertical = 10.dp),
        ) {
            Canvas(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(175.dp)
                    .pointerInput(Unit) {
                        detectTapGestures { pt ->
                            val t = (pt.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            probeNm = (380f + t * 400f).coerceIn(380f, 780f)
                        }
                    }
                    .pointerInput(Unit) {
                        detectHorizontalDragGestures { change, _ ->
                            change.consume()
                            val t = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            probeNm = (380f + t * 400f).coerceIn(380f, 780f)
                        }
                    },
            ) {
                val w = size.width
                val h = size.height
                val gridColor = if (palette.isLight) Color(0x16151517) else Color(0x14FFFFFF)
                for (i in 1..7) {
                    val x = w * (i / 8f)
                    drawLine(gridColor, Offset(x, 6f), Offset(x, h - 6f), 1f)
                }
                for (j in 1..3) {
                    val y = h * (j / 4f)
                    drawLine(gridColor, Offset(0f, y), Offset(w, y), 1f)
                }

                // Soft underlying active stock B/G/R sensitivity curves
                val sens = stock?.baseline?.sensitivity
                if (sens != null && sens.size >= 3 && sens.all { it.size >= 8 }) {
                    val flat = sens.flatten()
                    val lo = flat.minOrNull() ?: 0.0
                    val span = ((flat.maxOrNull() ?: 1.0) - lo).coerceAtLeast(0.05)
                    listOf(2 to palette.curveBlue, 1 to palette.curveGreen, 0 to palette.curveRed).forEach { (idx, col) ->
                        val p = Path()
                        val arr = sens[idx]
                        arr.forEachIndexed { k, v ->
                            val t = k.toFloat() / (arr.lastIndex.coerceAtLeast(1))
                            val yN = ((v - lo) / span).coerceIn(0.0, 1.0)
                            val px = t * w
                            val py = h - 10f - (yN * (h - 24f)).toFloat()
                            if (k == 0) p.moveTo(px, py) else p.lineTo(px, py)
                        }
                        drawPath(p, color = col.copy(alpha = 0.34f), style = Stroke(1.3.dp.toPx()))
                    }
                } else {
                    listOf(
                        Triple(0.20, 0.09, palette.curveBlue),
                        Triple(0.48, 0.10, palette.curveGreen),
                        Triple(0.74, 0.09, palette.curveRed),
                    ).forEach { (c, sw, col) ->
                        val p = Path()
                        for (s in 0..80) {
                            val t = s / 80.0
                            val v = 0.78 * exp(-0.5 * ((t - c) / sw) * ((t - c) / sw))
                            val px = (t * w).toFloat()
                            val py = h - 10f - (v * (h - 24f)).toFloat()
                            if (s == 0) p.moveTo(px, py) else p.lineTo(px, py)
                        }
                        drawPath(p, color = col.copy(alpha = 0.32f), style = Stroke(1.3.dp.toPx()))
                    }
                }

                val minY = if (showDensity) -0.4 else 0.0
                val maxY = if (showDensity) 2.0 else if (compensated) 160.0 else 105.0
                val ySpan = (maxY - minY).coerceAtLeast(1e-5)

                val toPlot = if (compareAll) {
                    LensFilter.entries.filter { it != activeFilter } + listOf(activeFilter)
                } else {
                    listOf(activeFilter)
                }

                toPlot.forEach { lf ->
                    val isMain = lf == activeFilter
                    val col = Color(0xFF000000.toInt() or lf.rgbHex)
                    val path = Path()
                    for (s in 0..80) {
                        val nm = 380f + (s / 80f) * 400f
                        val valY = sampleValue(lf, nm)
                        val normY = ((valY - minY) / ySpan).coerceIn(0.0, 1.0)
                        val px = (s / 80f) * w
                        val py = h - 10f - (normY * (h - 24f)).toFloat()
                        if (s == 0) path.moveTo(px, py) else path.lineTo(px, py)
                    }
                    drawPath(
                        path,
                        color = if (isMain) col else col.copy(alpha = 0.34f),
                        style = Stroke(width = if (isMain) 2.6.dp.toPx() else 1.2.dp.toPx()),
                    )
                }

                // Live draggable wavelength probe crosshair
                val ptX = ((probeNm - 380f) / 400f).coerceIn(0f, 1f) * w
                val ptNormY = ((probeVal - minY) / ySpan).coerceIn(0.0, 1.0)
                val ptY = h - 10f - (ptNormY * (h - 24f)).toFloat()
                drawLine(palette.signal.copy(alpha = 0.56f), Offset(ptX, 6f), Offset(ptX, h - 6f), 1.2.dp.toPx())
                drawCircle(palette.signal, radius = 4.5.dp.toPx(), center = Offset(ptX, ptY))
                drawCircle(Color.White, radius = 8.dp.toPx(), center = Offset(ptX, ptY), style = Stroke(1.3.dp.toPx()))
            }

            Spacer(Modifier.height(4.dp))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(2.dp)
                    .clip(RoundedCornerShape(1.dp))
                    .background(
                        Brush.horizontalGradient(
                            0.00f to Color(0xFF6C4CFF),
                            0.22f to Color(0xFF3A8DFF),
                            0.46f to Color(0xFF3CD998),
                            0.68f to Color(0xFFF0C94D),
                            0.85f to Color(0xFFF06D42),
                            1.00f to Color(0xFFC92D35),
                        ),
                    ),
            )
            Spacer(Modifier.height(4.dp))
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                listOf("380", "480", "580", "680", "780 NM").forEach { lbl ->
                    Text(lbl, fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                }
            }
        }

        // Plot controls
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            OpticalPill("%T", !showDensity, { showDensity = false }, Modifier.weight(1f))
            OpticalPill("Density OD", showDensity, { showDensity = true }, Modifier.weight(1f))
            OpticalPill(if (compensated) "Comp" else "Raw", compensated, { compensated = !compensated }, Modifier.weight(1f))
            OpticalPill("All 7", compareAll, { compareAll = !compareAll }, Modifier.weight(1f))
        }

        // Live 3-Ray Optical Path Diagram
        OpticalPathDiagram(filter = activeFilter)

        // 03 / EMULSION LAYER ATTENUATION
        OpticalSectionHeader(
            index = "03",
            title = "Emulsion layer attenuation",
            trailing = stock?.name?.uppercase() ?: "D55 WHITE",
        )
        OpticalLedger(
            entries = listOf(
                OpticalLedgerEntry("Blue 440nm", String.format(Locale.US, "%+.2f EV", evB), labelColor = palette.curveBlue),
                OpticalLedgerEntry("Green 545nm", String.format(Locale.US, "%+.2f EV", evG), labelColor = palette.curveGreen),
                OpticalLedgerEntry("Red 640nm", String.format(Locale.US, "%+.2f EV", evR), labelColor = palette.curveRed),
            ),
        )

        Text(activeFilter.summary, fontSize = 12.5.sp, color = palette.ink, lineHeight = 18.sp)
        Text(activeFilter.curveNote, fontSize = 11.5.sp, color = palette.ink2, lineHeight = 17.sp)

        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (mounted != null) {
                OpticalPill(
                    text = "Remove Glass",
                    active = false,
                    onClick = { onMount(null) },
                    modifier = Modifier.weight(1f).height(40.dp),
                )
            }
            Button(
                onClick = {
                    if (mounted != activeFilter) onMount(activeFilter)
                    onDismiss()
                },
                colors = ButtonDefaults.buttonColors(
                    containerColor = palette.invBg,
                    contentColor = palette.invInk,
                ),
                shape = RoundedCornerShape(7.dp),
                modifier = Modifier.weight(1.35f).height(40.dp),
            ) {
                Text(
                    if (mounted == activeFilter) "Return to Darkroom" else "Mount ${activeFilter.code} on Bayonet",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                )
            }
        }
    }
}

/**
 * Angled optical-glass reveal wipe (450 ms smoothstep) with a luminous skewed optical
 * glass refraction meniscus edge gliding smoothly across the live photograph whenever
 * a filter mounts or unmounts.
 */
@Composable
fun LensRevealImage(
    bitmap: Bitmap,
    lens: LensFilter?,
    frameKey: String,
    contentDescription: String,
    modifier: Modifier = Modifier,
) {
    var displayedLens by remember(frameKey) { mutableStateOf(lens) }
    var lastBitmap by remember(frameKey) { mutableStateOf(bitmap) }
    var outgoingBitmap by remember(frameKey) { mutableStateOf<Bitmap?>(null) }
    var wipeTint by remember(frameKey) { mutableStateOf(Color.White) }
    val wipeProgress = remember(frameKey) { Animatable(1f) }

    LaunchedEffect(bitmap, lens) {
        if (lens != displayedLens && lastBitmap !== bitmap) {
            outgoingBitmap = lastBitmap
            wipeTint = lens?.let { Color(0xFF000000.toInt() or it.rgbHex) } ?: Color(0xFFFFE8CD)
            displayedLens = lens
            lastBitmap = bitmap
            wipeProgress.snapTo(0f)
            wipeProgress.animateTo(1f, animationSpec = tween(durationMillis = 450))
            outgoingBitmap = null
        } else {
            displayedLens = lens
            lastBitmap = bitmap
        }
    }

    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        Image(
            bitmap = bitmap.asImageBitmap(),
            contentDescription = contentDescription,
            contentScale = ContentScale.Fit,
            modifier = Modifier.fillMaxSize(),
        )

        val prev = outgoingBitmap
        if (prev != null && wipeProgress.value < 0.999f) {
            val t = wipeProgress.value.coerceIn(0f, 1f)
            val smooth = t * t * (3f - 2f * t)
            val edge = 1.38f * smooth - 0.28f

            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        drawRect(
                            brush = Brush.linearGradient(
                                colors = listOf(Color.Transparent, Color.White),
                                start = Offset(edge * size.width, 0.44f * size.height),
                                end = Offset((edge + 0.18f) * size.width, 0.50f * size.height),
                            ),
                            blendMode = BlendMode.DstIn,
                        )
                    },
            ) {
                Image(
                    bitmap = prev.asImageBitmap(),
                    contentDescription = null,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
            }

            // Luminous angled optical glass refraction meniscus edge
            LensRevealOverlay(progress = smooth, tint = wipeTint, modifier = Modifier.fillMaxSize())
        }
    }
}

@Composable
fun LensRevealOverlay(
    progress: Float,
    tint: Color,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier = modifier) {
        val edgeCenterX = (1.38f * progress - 0.19f) * size.width
        val bandW = 56.dp.toPx()
        val fade = (1f - progress * 0.65f).coerceIn(0f, 1f)
        if (edgeCenterX > -bandW && edgeCenterX < size.width + bandW) {
            rotate(degrees = -6f, pivot = Offset(edgeCenterX, size.height * 0.5f)) {
                drawRect(
                    brush = Brush.horizontalGradient(
                        0.00f to Color.Transparent,
                        0.42f to tint.copy(alpha = 0.24f * fade),
                        0.52f to Color.White.copy(alpha = 0.44f * fade),
                        0.60f to tint.copy(alpha = 0.14f * fade),
                        1.00f to Color.Transparent,
                        startX = edgeCenterX - bandW * 0.5f,
                        endX = edgeCenterX + bandW * 0.5f,
                    ),
                    topLeft = Offset(edgeCenterX - bandW * 0.5f, -size.height * 0.18f),
                    size = Size(bandW, size.height * 1.36f),
                )
            }
        }
    }
}
