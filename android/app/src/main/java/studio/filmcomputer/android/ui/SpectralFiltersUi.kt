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
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Description
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import studio.filmcomputer.android.core.LensFilter
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Machined matte-anodized filter ring with micro-knurling, multi-coated optical glass,
 * curved meniscus reflection, and 12-o'clock engraved alignment tick.
 * Mirrors native/SpectralFilters.swift FilterRing.
 */
@Composable
fun MachinedFilterRing(
    filter: LensFilter,
    seated: Boolean,
    size: Dp = 44.dp,
    lifting: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val glassColor = Color(0xFF000000.toInt() or filter.rgbHex)
    Canvas(modifier = modifier.size(size)) {
        val side = this.size.minDimension
        val bezel = (side * 0.095f).coerceIn(3.2f, 7.5f)
        val radius = side / 2f
        val innerRadius = (radius - bezel).coerceAtLeast(2f)
        val midRadius = (radius + innerRadius) / 2f
        val center = Offset(this.size.width / 2f, this.size.height / 2f)

        // Backlit multi-coated glass element (only when loose — when seated, aperture stays clear)
        if (!seated) {
            drawCircle(color = glassColor, radius = innerRadius, center = center)
            drawCircle(
                brush = Brush.radialGradient(
                    0.0f to Color.Transparent,
                    0.68f to Color.Black.copy(alpha = 0.06f),
                    1.0f to Color.Black.copy(alpha = 0.25f),
                    center = center,
                    radius = innerRadius,
                ),
                radius = innerRadius,
                center = center,
            )
            drawCircle(
                brush = Brush.linearGradient(
                    colors = listOf(Color.White.copy(alpha = 0.12f), Color.Transparent, Color.Black.copy(alpha = 0.15f)),
                    start = Offset(center.x - innerRadius, center.y - innerRadius),
                    end = Offset(center.x + innerRadius, center.y + innerRadius),
                ),
                radius = innerRadius,
                center = center,
            )
            // Curved meniscus anti-reflective sheen
            drawOval(
                brush = Brush.linearGradient(
                    colors = listOf(Color.White.copy(alpha = 0.38f), Color.White.copy(alpha = 0.09f), Color.Transparent),
                    start = Offset(center.x - innerRadius * 0.55f, center.y - innerRadius * 0.72f),
                    end = Offset(center.x + innerRadius * 0.2f, center.y),
                ),
                topLeft = Offset(center.x - innerRadius * 0.62f, center.y - innerRadius * 0.68f),
                size = Size(innerRadius * 1.1f, innerRadius * 0.54f),
            )
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(Color.White.copy(alpha = 0.18f), Color.Transparent),
                    center = Offset(center.x + innerRadius * 0.42f, center.y + innerRadius * 0.44f),
                    radius = innerRadius * 0.55f,
                ),
                radius = innerRadius,
                center = center,
            )
            drawCircle(Color.Black.copy(alpha = 0.30f), radius = innerRadius, center = center, style = Stroke(width = 1f))
        }

        // Satin anodized aluminum barrel
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color(0xFF38383C), Color(0xFF1D1D20), Color(0xFF0E0E10)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = midRadius,
            center = center,
            style = Stroke(width = bezel),
        )

        // Fine radial micro-knurling
        val ticks = (side * 0.8f).roundToInt().coerceIn(36, 72)
        val kIn = midRadius + bezel * 0.02f
        val kOut = radius - 0.8f
        for (i in 0 until ticks) {
            val a = (i.toDouble() / ticks) * kotlin.math.PI * 2.0
            val ca = cos(a).toFloat()
            val sa = sin(a).toFloat()
            drawLine(
                color = if (i % 2 == 0) Color.Black.copy(alpha = 0.44f) else Color.White.copy(alpha = 0.09f),
                start = Offset(center.x + ca * kIn, center.y + sa * kIn),
                end = Offset(center.x + ca * kOut, center.y + sa * kOut),
                strokeWidth = 0.8f,
            )
        }

        // Outer machined chamfer
        drawCircle(
            brush = Brush.linearGradient(
                colors = listOf(Color.White.copy(alpha = 0.34f), Color.White.copy(alpha = 0.08f), Color.White.copy(alpha = 0.03f)),
                start = Offset.Zero,
                end = Offset(side, side),
            ),
            radius = radius - 0.5f,
            center = center,
            style = Stroke(width = 0.9f),
        )

        // Stepped inner retaining groove + subtle tinted lip refraction
        drawCircle(Color.Black.copy(alpha = 0.72f), radius = innerRadius + bezel * 0.24f, center = center, style = Stroke(width = 1f))
        drawCircle(glassColor.copy(alpha = if (seated) 0.60f else 0.42f), radius = innerRadius + 0.5f, center = center, style = Stroke(width = 0.9f))

        // 12-o'clock engraved alignment tick (glows orange when seated)
        val tickW = max(2f, side * 0.034f)
        val tickH = max(3f, bezel * 0.52f)
        drawRoundRect(
            color = if (seated) FcColors.Marker else Color.White.copy(alpha = if (lifting) 0.92f else 0.70f),
            topLeft = Offset(center.x - tickW / 2f, center.y - radius + bezel * 0.24f),
            size = Size(tickW, tickH),
            cornerRadius = CornerRadius(tickW / 2f, tickW / 2f),
        )
    }
}

/**
 * Interactive anodized lens barrel + animated spring bayonet filter mount.
 * Mirrors native/SpectralFilters.swift: tap OR drag any of the 7 glass filter rings
 * onto the lens barrel; the ring lifts, scales from 40dp -> 82dp, twists -28° -> 0°,
 * and seats cleanly around the live circular proof aperture.
 */
@Composable
fun SpectralFiltersMount(
    mounted: LensFilter?,
    proofBitmap: Bitmap?,
    onSelect: (LensFilter?) -> Unit,
    onOpenDataSheet: (LensFilter) -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val filters = LensFilter.entries
    var draggedFilter by remember { mutableStateOf<LensFilter?>(null) }
    var dragPosPx by remember { mutableStateOf(Offset.Zero) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(172.dp),
    ) {
        val totalWidthPx = with(density) { maxWidth.toPx() }
        val pitchPx = totalWidthPx / filters.size
        val wellSizeDp = with(density) { (pitchPx - 4.dp.toPx()).toDp() }.coerceIn(34.dp, 42.dp)
        val barrelCenterPx = Offset(with(density) { 46.dp.toPx() }, with(density) { 46.dp.toPx() })
        val wellCenterYPx = with(density) { 126.dp.toPx() }
        val mountRadiusPx = with(density) { 54.dp.toPx() }

        val targeted = draggedFilter != null && hypot(
            dragPosPx.x - barrelCenterPx.x,
            dragPosPx.y - barrelCenterPx.y,
        ) < mountRadiusPx

        val displayFilter = draggedFilter ?: mounted

        // Top mount row: Lens Barrel + Info
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(92.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Anodized lens barrel housing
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
                Canvas(modifier = Modifier.size(88.dp)) {
                    val r = size.minDimension / 2f
                    val c = Offset(size.width / 2f, size.height / 2f)
                    drawCircle(
                        brush = Brush.linearGradient(
                            colors = listOf(Color(0xFF1D1D20), Color(0xFF0E0E10), Color(0xFF070708)),
                            start = Offset.Zero,
                            end = Offset(size.width, size.height),
                        ),
                        radius = r,
                        center = c,
                    )
                    // Concentric anti-reflection baffle rings
                    drawCircle(Color.White.copy(0.07f), radius = r - 2.2.dp.toPx(), center = c, style = Stroke(0.6.dp.toPx()))
                    drawCircle(Color.White.copy(0.10f), radius = r - 4.8.dp.toPx(), center = c, style = Stroke(0.6.dp.toPx()))
                    drawCircle(Color.Black.copy(0.85f), radius = r - 7.2.dp.toPx(), center = c, style = Stroke(0.8.dp.toPx()))
                    // 12-o'clock bayonet alignment dot (visible when bare)
                    if (mounted == null) {
                        drawCircle(Color.White.copy(0.32f), radius = 1.4.dp.toPx(), center = Offset(c.x, c.y - 39.dp.toPx()))
                    }
                    // Outer chamfer lip
                    drawCircle(
                        brush = Brush.linearGradient(
                            colors = listOf(Color.White.copy(0.24f), Color.White.copy(0.06f), Color.White.copy(0.03f)),
                            start = Offset.Zero,
                            end = Offset(size.width, size.height),
                        ),
                        radius = r - 0.5f,
                        center = c,
                        style = Stroke(0.8.dp.toPx()),
                    )
                    if (targeted) {
                        drawCircle(FcColors.Marker, radius = r - 1f, center = c, style = Stroke(1.8.dp.toPx()))
                    }
                }

                // Live circular developed proof opening
                Box(
                    modifier = Modifier
                        .size(70.dp)
                        .clip(CircleShape)
                        .background(Color(0xFF0B0B0D)),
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
                        // Subtle dark optical glass reflection when opened from Camera without a static proof
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            drawCircle(
                                brush = Brush.radialGradient(
                                    colors = listOf(Color(0xFF1F2126), Color(0xFF0B0C0E)),
                                ),
                            )
                        }
                    }
                }
            }

            // Right metadata column
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    SectionCaption("Spectral filters")
                    IconButton(
                        onClick = { onOpenDataSheet(displayFilter ?: LensFilter.WARM) },
                        modifier = Modifier.size(28.dp),
                    ) {
                        Icon(Icons.Default.Description, "Filter data sheet", tint = FcColors.Silver, modifier = Modifier.size(15.dp))
                    }
                }
                Text(
                    text = displayFilter?.let { "${it.code}  ${it.label}" } ?: "Bare lens",
                    fontSize = 16.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = FcColors.Ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (displayFilter != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Text(
                            displayFilter.compensation,
                            fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace,
                            color = Color(0xFF000000.toInt() or displayFilter.rgbHex),
                        )
                        if (draggedFilter == null && mounted != null) {
                            Text(
                                "Remove",
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                color = FcColors.Marker,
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
                        "Tap or drag glass onto the lens",
                        fontSize = 12.sp,
                        color = FcColors.SilverDim,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        // Bottom recessed wells (tap or drag pickup)
        filters.forEachIndexed { idx, lf ->
            val on = mounted == lf
            val slotX = (idx + 0.5f) * pitchPx

            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier
                    .width(with(density) { pitchPx.toDp() })
                    .offset { IntOffset((idx * pitchPx).roundToInt(), with(density) { 104.dp.toPx() }.roundToInt()) }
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
                                dragPosPx = Offset(idx * pitchPx + local.x, with(density) { 104.dp.toPx() } + local.y)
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
                                colors = listOf(Color.Black.copy(0.78f), Color(0xFF141416)),
                                start = Offset.Zero,
                                end = Offset(size.width, size.height),
                            ),
                            radius = r,
                        )
                        drawCircle(
                            color = if (on) FcColors.Marker.copy(0.85f) else Color.White.copy(0.12f),
                            radius = r - 0.5f,
                            style = Stroke(if (on) 1.2.dp.toPx() else 0.7.dp.toPx()),
                        )
                    }
                    if (on) {
                        Icon(Icons.Default.Check, null, tint = FcColors.Marker, modifier = Modifier.size(14.dp))
                    }
                }
                Spacer(Modifier.height(5.dp))
                Text(
                    lf.code,
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold,
                    color = if (on) FcColors.Marker else FcColors.Silver,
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
 * Magical angled optical-glass reveal wipe (exact port of LensReveal in native/SpectralFilters.swift).
 * When the mounted spectral filter changes and the new render arrives, the outgoing photograph
 * glides away behind a smoothstep diagonal optical edge over 450 ms with a whisper-subtle glint.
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
            wipeTint = lens?.let { Color(0xFF000000.toInt() or it.rgbHex) } ?: Color.White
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
        // Incoming newly-filtered print underneath
        Image(
            bitmap = bitmap.asImageBitmap(),
            contentDescription = contentDescription,
            contentScale = ContentScale.Fit,
            modifier = Modifier.fillMaxSize(),
        )

        // Outgoing print masked away by the traveling angled glass edge
        val prev = outgoingBitmap
        if (prev != null && wipeProgress.value < 0.999f) {
            val t = wipeProgress.value.coerceIn(0f, 1f)
            val edge = 1.4f * t * t * (3f - 2f * t) - 0.3f
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        // DstIn mask: transparent behind the glass edge, opaque ahead of it
                        drawRect(
                            brush = Brush.linearGradient(
                                colors = listOf(Color.Transparent, Color.White),
                                start = Offset(edge * size.width, 0.46f * size.height),
                                end = Offset((edge + 0.20f) * size.width, 0.50f * size.height),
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

            // Whisper-subtle optical glass edge sheen traveling across the reveal line
            Canvas(modifier = Modifier.fillMaxSize()) {
                val gx = (edge + 0.10f) * size.width
                if (gx > -40f && gx < size.width + 40f) {
                    drawRect(
                        brush = Brush.horizontalGradient(
                            0.0f to Color.Transparent,
                            0.5f to wipeTint.copy(alpha = 0.22f * (1f - t)),
                            1.0f to Color.Transparent,
                            startX = gx - 28.dp.toPx(),
                            endX = gx + 28.dp.toPx(),
                        ),
                    )
                }
            }
        }
    }
}
