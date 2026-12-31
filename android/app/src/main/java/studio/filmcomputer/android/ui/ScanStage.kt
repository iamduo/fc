package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.delay
import studio.filmcomputer.android.core.*
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

@Composable
internal fun ScanStage(
    engine: DarkroomEngine, frame: Frame, s: ScanState, shallow: Boolean, modifier: Modifier,
) {
    val palette = LocalOpticalPalette.current
    val grid = s.mode == ScanMode.OUTPUTS
    val strip = !grid && s.mode != ScanMode.PINNED && !s.collapsed && s.tab != ScanTab.INSPECT
    val modes = listOfNotNull(
        ScanMode.ADJUSTED, ScanMode.ORIGINAL, ScanMode.WIPE,
        if (s.stock.paper) ScanMode.OUTPUTS else ScanMode.LIGHTBOX,
        ScanMode.PINNED.takeIf { s.pinned != null },
    )
    Column(modifier.background(palette.rail)) {
        Row(Modifier.fillMaxWidth().background(palette.rail), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).horizontalScroll(rememberScrollState())) {
                modes.forEach { mode ->
                    val selected = s.mode == mode
                    ScanTextButton(
                        mode.title,
                        selected,
                        Modifier
                            .testTag("scan-compare-" + mode.name.lowercase())
                            .drawUnderline(selected, palette.ink),
                    ) { s.select(mode) }
                }
            }
            IconButton({ s.collapsed = !s.collapsed }, Modifier.size(36.dp)) {
                Icon(
                    if (s.collapsed) Icons.Default.FullscreenExit else Icons.Default.Fullscreen,
                    if (s.collapsed) "Show controls" else "Hide controls",
                    tint = palette.ink2,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
        HairlineDivider()
        if (grid) {
            OutputGrid(engine, frame, s)
        } else {
            var tileAspect by remember { mutableFloatStateOf(1.5f) }
            ScanPhoto(
                engine, frame, s, if (strip) tileAspect else null,
                Modifier.weight(1f).fillMaxWidth().background(s.surround),
            )
            HairlineDivider()
            if (s.mode == ScanMode.PINNED && !s.bypass) {
                Row(Modifier.fillMaxWidth().background(palette.rail).horizontalScroll(rememberScrollState())) {
                    PinnedLayout.entries.forEach { layout ->
                        ScanTextButton(layout.title, s.pinLayout == layout) {
                            s.pinLayout = layout
                            s.transform = StageTransform()
                        }
                    }
                    ScanTextButton("Fit") { s.transform = StageTransform() }
                    ScanTextButton("Unpin") { s.unpinProof() }
                }
                return@Column
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (strip) {
                    Row(
                        Modifier
                            .weight(1f)
                            .heightIn(min = 34.dp)
                            .clickable { s.numeric = s.active }
                            .padding(horizontal = 4.dp)
                            .testTag("scan-active-numeric"),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            s.active.shortTitle.uppercase(),
                            fontSize = 10.sp,
                            fontFamily = FontFamily.Monospace,
                            letterSpacing = 0.7.sp,
                            maxLines = 1,
                            fontWeight = FontWeight.Medium,
                            color = palette.ink2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Text(
                            "  " + s.active.format(s.finish.value(s.active)),
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = palette.signal,
                            maxLines = 1,
                        )
                    }
                } else {
                    Text(
                        s.outputTitle.uppercase(),
                        Modifier.weight(1f).padding(start = 6.dp),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 0.8.sp,
                        color = palette.ink2,
                    )
                }
                if (strip) {
                    ScanTextButton(if (s.second != null) "Clear 2nd" else "Pin 2nd", s.second != null) {
                        s.placingSecond = s.second == null
                        s.second = if (s.placingSecond) Offset(if (s.point.x < .5f) .75f else .25f, .32f) else null
                        s.actualPixels = false
                        s.loupe = false
                    }
                }
            }
            if (strip) {
                ScanStrip(engine, frame, s, shallow) { tileAspect = it }
            }
        }
    }
}

private fun Modifier.drawUnderline(selected: Boolean, color: Color): Modifier = drawBehind {
    if (selected) drawLine(color, Offset(0f, size.height), Offset(size.width, size.height), 2.dp.toPx())
}

@Composable
private fun OutputGrid(engine: DarkroomEngine, frame: Frame, s: ScanState) {
    val palette = LocalOpticalPalette.current
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .background(palette.rail)
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 10.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            OpticalPill("Same settings", !s.savedFinishes, { s.savedFinishes = false })
            OpticalPill("Saved finishes", s.savedFinishes, { s.savedFinishes = true })
            OpticalPill(if (s.linkedDetail) "Full frame" else "Linked detail", s.linkedDetail, { s.linkedDetail = !s.linkedDetail })
        }
        HairlineDivider()
        Column(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(palette.well)
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            PrintPaper.entries.chunked(2).forEach { row ->
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    row.forEach { paper ->
                        val chosen = paper.code == s.outputId
                        val target = s.paper(paper)
                        val edit = when {
                            s.bypass -> target.withScan(s.stock, ScanFinish())
                            !s.savedFinishes || chosen -> s.live(s.finish, target)
                            else -> target
                        }
                        val decision = s.draft.frozen ?: s.decision
                        var thumb by remember { mutableStateOf<Bitmap?>(null) }
                        LaunchedEffect(edit, decision) {
                            if (decision == null) return@LaunchedEffect
                            if (s.adjusting) delay(85)
                            thumb = s.render { engine.renderThumbnail(frame, edit, decision, 620) }
                        }
                        val shape = RoundedCornerShape(6.dp)
                        Box(
                            Modifier
                                .weight(1f)
                                .fillMaxHeight()
                                .clip(shape)
                                .background(Color.Black)
                                .proofBorder(chosen)
                                .semantics { selected = chosen }
                                .clickable(role = Role.Button) { s.choose(paper) },
                            contentAlignment = Alignment.Center,
                        ) {
                            val bmp = thumb
                            if (bmp == null) {
                                CircularProgressIndicator(color = palette.wellSignal, modifier = Modifier.size(18.dp), strokeWidth = 1.6.dp)
                            } else if (s.linkedDetail) {
                                DetailCrop(bmp, s.point, Modifier.fillMaxSize())
                            } else {
                                Image(bmp.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                            }
                            Row(
                                modifier = Modifier
                                    .align(Alignment.BottomStart)
                                    .fillMaxWidth()
                                    .padding(7.dp)
                                    .clip(RoundedCornerShape(5.dp))
                                    .background(palette.glass)
                                    .border(1.dp, palette.glassLine, RoundedCornerShape(5.dp))
                                    .padding(horizontal = 8.dp, vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                if (chosen) Box(Modifier.size(5.dp).clip(CircleShape).background(palette.wellSignal))
                                Text(
                                    paper.label,
                                    color = Color(0xFFF3F2EE),
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Medium,
                                    fontSize = 9.5.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                    if (row.size == 1) {
                        Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

private fun Rect.normalized(p: Offset) = Offset(
    ((p.x - left) / width).coerceIn(0f, 1f),
    ((p.y - top) / height).coerceIn(0f, 1f),
)

private fun Rect.at(p: Offset) = Offset(left + p.x * width, top + p.y * height)

private fun detailBox(point: Offset, aspect: Float, tileAspect: Float, fraction: Float = .17f): Rect {
    val w = min(fraction, tileAspect / aspect)
    val h = min(1f, w * aspect / tileAspect)
    val x = (point.x - w / 2).coerceIn(0f, 1f - w)
    val y = (point.y - h / 2).coerceIn(0f, 1f - h)
    return Rect(x, y, x + w, y + h)
}

private fun DrawScope.paint(bitmap: Bitmap, area: Rect) {
    if (area.isEmpty || !area.isFinite) return
    drawImage(
        bitmap.asImageBitmap(),
        dstOffset = IntOffset(area.left.roundToInt(), area.top.roundToInt()),
        dstSize = IntSize(area.width.roundToInt().coerceAtLeast(1), area.height.roundToInt().coerceAtLeast(1)),
        filterQuality = FilterQuality.Medium,
    )
}

private fun DrawScope.numberedBracket(
    photo: Rect,
    p: Offset,
    tileAspect: Float,
    color: Color,
    tag: String,
    textMeasurer: androidx.compose.ui.text.TextMeasurer,
) {
    if (photo.isEmpty || tileAspect <= 0f) return
    val unit = detailBox(p, photo.width / photo.height, tileAspect)
    val crop = Rect(photo.at(unit.topLeft), photo.at(unit.bottomRight))
    val arm = min(12.dp.toPx(), crop.size.minDimension * .30f)
    for (x in listOf(crop.left, crop.right)) for (y in listOf(crop.top, crop.bottom)) {
        val corner = Offset(x, y)
        val dx = Offset(if (x == crop.left) arm else -arm, 0f)
        val dy = Offset(0f, if (y == crop.top) arm else -arm)
        for (d in listOf(dx, dy)) {
            drawLine(Color.Black.copy(.72f), corner, corner + d, 3.dp.toPx())
            drawLine(color, corner, corner + d, 1.5.dp.toPx())
        }
    }
    // Crisp numbered target chip ([1] white or [2] Rebate Gold)
    val layout = textMeasurer.measure(
        text = tag,
        style = TextStyle(
            fontSize = 8.5.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Bold,
            color = Color(0xFF0A0A0C),
        ),
    )
    val padH = 3.5.dp.toPx()
    val padV = 1.dp.toPx()
    drawRect(
        color = color,
        topLeft = Offset(crop.left, crop.top),
        size = Size(layout.size.width + padH * 2f, layout.size.height + padV * 2f),
    )
    drawText(layout, topLeft = Offset(crop.left + padH, crop.top + padV))
}

/** Both panes share pan and magnification. Each image keeps its own framing. */
@Composable
private fun PinnedPair(s: ScanState, proof: Bitmap?, modifier: Modifier) {
    val palette = LocalOpticalPalette.current
    @Composable fun pane(bmp: Bitmap?, title: String, area: Modifier) {
        Box(
            area.clipToBounds().pointerInput(bmp, s.pinLayout) {
                if (bmp == null) return@pointerInput
                detectTransformGestures { centroid, pan, zoom, _ ->
                    s.transform = PhotoStageGeometry.applyTransform(
                        s.transform, zoom, pan.x, pan.y,
                        centroid.x, centroid.y, size.width.toFloat(), size.height.toFloat(),
                        bmp.width.toFloat(), bmp.height.toFloat(),
                    )
                }
            },
            contentAlignment = Alignment.Center,
        ) {
            if (bmp == null) {
                CircularProgressIndicator(color = palette.wellSignal, modifier = Modifier.size(20.dp), strokeWidth = 1.8.dp)
            } else {
                Image(
                    bmp.asImageBitmap(),
                    title,
                    Modifier.fillMaxSize().graphicsLayer {
                        scaleX = s.transform.scale
                        scaleY = s.transform.scale
                        translationX = s.transform.offsetX
                        translationY = s.transform.offsetY
                    },
                    contentScale = ContentScale.Fit,
                )
            }
            Text(
                title.uppercase(),
                Modifier
                    .align(Alignment.TopStart)
                    .padding(8.dp)
                    .clip(RoundedCornerShape(5.dp))
                    .background(palette.glass)
                    .border(1.dp, palette.glassLine, RoundedCornerShape(5.dp))
                    .padding(horizontal = 7.dp, vertical = 3.dp),
                fontSize = 9.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.7.sp,
                color = Color(0xFFF3F2EE),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
    val name = "Pinned · " + s.pinName
    val working = "Adjusted · " + s.outputTitle
    if (s.pinLayout == PinnedLayout.SIDE) {
        Row(modifier) {
            pane(proof, name, Modifier.weight(1f).fillMaxHeight())
            VerticalDivider(color = palette.line)
            pane(s.previewBitmap, working, Modifier.weight(1f).fillMaxHeight())
        }
    } else {
        Column(modifier) {
            pane(proof, name, Modifier.weight(1f).fillMaxWidth())
            HairlineDivider()
            pane(s.previewBitmap, working, Modifier.weight(1f).fillMaxWidth())
        }
    }
}

@Composable
private fun ScanPhoto(
    engine: DarkroomEngine, frame: Frame, s: ScanState, tileAspect: Float?, modifier: Modifier,
) {
    val palette = LocalOpticalPalette.current
    val textMeasurer = rememberTextMeasurer()
    val decision = s.draft.frozen ?: s.decision
    val mode = if (s.bypass) ScanMode.ORIGINAL else s.mode
    val wipe = mode == ScanMode.WIPE || mode == ScanMode.PINNED
    val reference = when (mode) {
        ScanMode.ORIGINAL, ScanMode.WIPE -> s.draft.withScan(s.stock, ScanFinish())
        ScanMode.LIGHTBOX -> s.draft.copy(slideView = "lightbox")
        ScanMode.PINNED -> s.pinned
        else -> null
    }
    var comparison by remember(reference) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(reference, decision, s.clipping) {
        if (reference != null && decision != null) {
            comparison = s.render {
                engine.renderScanPreview(frame, reference, reference.frozen ?: decision, 1200, s.clipping)?.bitmap
            }
        }
    }
    if (mode == ScanMode.PINNED && s.pinLayout != PinnedLayout.WIPE) {
        PinnedPair(s, comparison, modifier)
        return
    }
    val main = if (reference != null && !wipe) comparison else s.previewBitmap
    var viewport by remember { mutableStateOf(IntSize.Zero) }
    val actual = s.actualPixels && !s.bypass && !s.clipping && s.maskZone < 0
    val loupe = s.loupe && !actual
    val nativeEdit = if (reference != null && !wipe) reference else s.live()
    var native by remember { mutableStateOf<Bitmap?>(null) }
    val lensSize = min(viewport.width, viewport.height).coerceIn(1, 380)
    LaunchedEffect(actual, loupe, viewport, s.point, nativeEdit, decision, s.adjusting) {
        if ((!actual && !loupe) || decision == null || viewport.width == 0 || viewport.height == 0) {
            native = null
            return@LaunchedEffect
        }
        delay(if (s.adjusting) 95 else 45)
        native = s.render {
            engine.renderScanDetail(
                frame, nativeEdit, decision, s.point.x, s.point.y,
                if (actual) viewport.width else lensSize, if (actual) viewport.height else lensSize,
            )
        }
        if (native == null) {
            s.actualPixels = false
            s.loupe = false
            s.message("Native detail unavailable")
        }
    }
    val pixels = Framing.pixels(s.draft.crop, frame.width, frame.height)
    val w = main?.width?.toFloat() ?: 1f
    val h = main?.height?.toFloat() ?: 1f
    val transform = s.transform
    val fit = min(viewport.width / w, viewport.height / h) * transform.scale
    val center = Offset(viewport.width / 2f + transform.offsetX, viewport.height / 2f + transform.offsetY)
    val rect = Rect(center.x - w * fit / 2, center.y - h * fit / 2, center.x + w * fit / 2, center.y + h * fit / 2)
    val currentRect by rememberUpdatedState(rect)

    Box(modifier.clipToBounds().onSizeChanged { viewport = it }, contentAlignment = Alignment.Center) {
        if (main == null || (wipe && comparison == null)) {
            CircularProgressIndicator(color = palette.wellSignal, modifier = Modifier.size(22.dp), strokeWidth = 1.8.dp)
        }
        Canvas(
            Modifier
                .fillMaxSize()
                .semantics { contentDescription = "Finish photograph" }
                .pointerInput(wipe, actual, w, h) {
                    detectTapGestures(
                        onDoubleTap = { p ->
                            s.actualPixels = false
                            s.transform = PhotoStageGeometry.toggleDoubleTap(
                                s.transform, p.x, p.y,
                                size.width.toFloat(), size.height.toFloat(), w, h,
                            )
                        },
                        onTap = { p ->
                            if (currentRect.contains(p)) {
                                val pos = currentRect.normalized(p)
                                when {
                                    s.sampling -> { s.pendingSample = pos; s.sampling = false }
                                    s.placingSecond -> { s.second = pos; s.placingSecond = false }
                                    actual -> { s.actualPixels = false; s.transform = StageTransform() }
                                    else -> s.point = pos
                                }
                            }
                        },
                    )
                }
                .pointerInput(wipe, actual, w, h) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val r = currentRect
                        val isSecond = s.second?.let {
                            (down.position - r.at(it)).getDistance() < (down.position - r.at(s.point)).getDistance()
                        } == true
                        var moved = false
                        var zooming = false
                        do {
                            val event = awaitPointerEvent()
                            val touch = event.changes.first()
                            if (event.changes.size > 1) zooming = true
                            if ((touch.position - down.position).getDistance() > viewConfiguration.touchSlop) moved = true
                            if (!moved && !zooming) continue
                            val delta = touch.position - touch.previousPosition
                            val pos = currentRect.normalized(touch.position)
                            when {
                                zooming || (s.transform.isZoomed && !wipe && !s.loupe) -> {
                                    s.actualPixels = false
                                    val centroid = event.calculateCentroid()
                                    if (centroid.isSpecified) {
                                        s.transform = PhotoStageGeometry.applyTransform(
                                            s.transform, event.calculateZoom(), event.calculatePan().x, event.calculatePan().y,
                                            centroid.x, centroid.y, size.width.toFloat(), size.height.toFloat(), w, h,
                                        )
                                    }
                                }
                                wipe -> s.split = pos.x.coerceIn(.02f, .98f)
                                actual -> s.point = Offset(
                                    (s.point.x - delta.x / pixels.w).coerceIn(0f, 1f),
                                    (s.point.y - delta.y / pixels.h).coerceIn(0f, 1f),
                                )
                                isSecond && !s.loupe -> { s.second = pos; s.placingSecond = false }
                                else -> s.point = pos
                            }
                            event.changes.forEach { it.consume() }
                        } while (event.changes.any { it.pressed })
                    }
                },
        ) {
            val image = native
            if (actual && image != null) {
                drawImage(image.asImageBitmap(), Offset((size.width - image.width) / 2, (size.height - image.height) / 2))
            } else if (main != null) {
                paint(main, rect)
                val other = comparison
                if (wipe && other != null) {
                    val x = rect.left + s.split * rect.width
                    clipRect(rect.left, rect.top, x, rect.bottom) { paint(other, rect) }
                    drawLine(Color(0xFFF3F2EE), Offset(x, rect.top), Offset(x, rect.bottom), 1.6.dp.toPx())
                    drawCircle(palette.wellSignal, 7.dp.toPx(), Offset(x, rect.center.y))
                } else if (tileAspect != null) {
                    numberedBracket(rect, s.point, tileAspect, Color(0xFFF3F2EE), "1", textMeasurer)
                    s.second?.let { numberedBracket(rect, it, tileAspect, palette.wellSignal, "2", textMeasurer) }
                }
                if (loupe && image != null) {
                    val at = Offset(if (s.point.x < .5f) size.width - image.width - 8.dp.toPx() else 8.dp.toPx(), 8.dp.toPx())
                    drawImage(image.asImageBitmap(), at)
                    drawRect(palette.wellSignal, at, Size(image.width.toFloat(), image.height.toFloat()), style = Stroke(1.2.dp.toPx()))
                    drawCircle(palette.wellSignal, 9.dp.toPx(), rect.at(s.point), style = Stroke(1.8.dp.toPx()))
                }
            }
        }
        OpticalFiducialsOverlay(inset = 6.dp, arm = 8.dp)
        val message = when {
            s.sampling -> "TAP A NEUTRAL AREA"
            s.placingSecond -> "TAP TO PLACE 2ND CROP"
            s.bypass -> "BYPASS"
            s.clipping -> "CLIPPING OVERLAY"
            wipe -> if (mode == ScanMode.PINNED) "PINNED  /  ADJUSTED" else "ORIGINAL  /  ADJUSTED"
            actual -> if (native == null) "LOADING 1:1 DETAIL…" else "NATIVE 1:1"
            else -> null
        }
        if (message != null) {
            Text(
                message,
                Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
                    .clip(CircleShape)
                    .background(palette.glass)
                    .border(1.dp, palette.glassLine, CircleShape)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
                fontSize = 9.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.8.sp,
                color = Color(0xFFF3F2EE),
            )
        }

        // Floating smoked-glass inspection dock (Fit · 1:1 · WIPE · 4× · CLIP · BYPASS)
        if (mode != ScanMode.PINNED) {
            OpticalFloatingDock(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 8.dp)
                    .horizontalScroll(rememberScrollState()),
            ) {
                OpticalDockButton(
                    label = "Fit",
                    active = !s.actualPixels && !s.transform.isZoomed && s.mode == ScanMode.ADJUSTED && !s.bypass,
                    uppercase = false,
                ) {
                    s.actualPixels = false
                    s.transform = StageTransform()
                    if (s.mode != ScanMode.ADJUSTED) s.select(ScanMode.ADJUSTED)
                    s.bypass = false
                }
                OpticalDockButton(
                    label = "1:1",
                    active = s.actualPixels,
                ) {
                    s.clipping = false
                    s.maskZone = -1
                    s.actualPixels = true
                    s.loupe = false
                    s.transform = StageTransform()
                    s.ensureCanvas()
                }
                OpticalDockDivider()
                OpticalDockButton(
                    label = "WIPE",
                    active = s.mode == ScanMode.WIPE,
                ) {
                    s.select(if (s.mode == ScanMode.WIPE) ScanMode.ADJUSTED else ScanMode.WIPE)
                }
                if (s.stock.paper) {
                    OpticalDockButton(
                        label = "4×",
                        active = false,
                    ) {
                        s.select(ScanMode.OUTPUTS)
                    }
                } else if (s.stock.slide) {
                    OpticalDockButton(
                        label = "LB",
                        active = s.mode == ScanMode.LIGHTBOX,
                    ) {
                        s.select(if (s.mode == ScanMode.LIGHTBOX) ScanMode.ADJUSTED else ScanMode.LIGHTBOX)
                    }
                }
                OpticalDockDivider()
                OpticalDockButton(
                    label = "CLIP",
                    accent = s.clipping,
                ) {
                    s.actualPixels = false
                    s.ensureCanvas()
                    s.clipping = !s.clipping
                }
                OpticalDockButton(
                    label = "BYPASS",
                    accent = s.bypass,
                ) {
                    s.actualPixels = false
                    s.bypass = !s.bypass
                }
            }
        }
    }
}

@Composable
internal fun DetailCrop(bmp: Bitmap, point: Offset, modifier: Modifier, fraction: Float = .17f) {
    Canvas(modifier.clipToBounds()) {
        if (size.isEmpty()) return@Canvas
        val crop = detailBox(point, bmp.width.toFloat() / bmp.height, size.width / size.height, fraction)
        val w = size.width / crop.width
        val h = size.height / crop.height
        paint(bmp, Rect(-crop.left * w, -crop.top * h, (1f - crop.left) * w, (1f - crop.top) * h))
    }
}

@Composable
private fun ScanStrip(
    engine: DarkroomEngine, frame: Frame, s: ScanState, shallow: Boolean, onAspect: (Float) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val control = s.active
    val base = s.committed
    val center = remember(control, s.outputId) { mutableDoubleStateOf(control.resetValue) }
    val aligned = control.alignCenter(center.doubleValue, base.value(control))
    SideEffect { center.doubleValue = aligned }
    val stops = control.stops(aligned, base)
    val value = s.finish.value(control)
    val secondary = s.second
    val decision = s.draft.frozen ?: s.decision
    val crops = remember(s.outputId, control) { mutableStateMapOf<Double, Bitmap>() }
    val lastRenderedKey = remember(s.outputId, control) { mutableStateOf<ScanStripKey?>(null) }
    val stripKey = decision?.let {
        ScanStripKey.from(frame.id, s.draft, base, control, stops, it) { finish -> s.live(finish) }
    }
    val adjusting = s.adjusting
    LaunchedEffect(stripKey, adjusting) {
        val key = stripKey ?: return@LaunchedEffect
        if (adjusting) return@LaunchedEffect
        if (lastRenderedKey.value == key && stops.all { crops.containsKey(it) }) return@LaunchedEffect
        delay(60)
        crops.keys.toList().filterNot { it in stops }.forEach { crops.remove(it) }
        for (stop in stops.sortedBy { abs(it - base.value(control)) }) {
            val trial = s.live(base.with(control, stop))
            // Share the 640 px scan plane with Finish interactive drags to avoid plane eviction.
            val bitmap = s.render { engine.renderScanPreview(frame, trial, key.decision, 640)?.bitmap }
            if (bitmap != null) crops[stop] = bitmap
        }
        lastRenderedKey.value = key
    }
    BoxWithConstraints(Modifier.fillMaxWidth().background(palette.rail).padding(horizontal = 8.dp)) {
        val height = if (shallow) (if (secondary != null) 56.dp else 40.dp)
        else (maxWidth * if (secondary == null) .13f else .19f).coerceIn(44.dp, 110.dp)
        val aspect = ((maxWidth - 12.dp) / 5) / (if (secondary == null) height else (height - 1.dp) / 2)
        SideEffect { onAspect(aspect) }
        Row(
            Modifier
                .fillMaxWidth()
                .height(height)
                .pointerInput(stops, control, base) {
                    awaitEachGesture {
                        val down = awaitFirstDown()
                        fun at(p: Offset): Double? = if (p.x in 0f..size.width.toFloat() && p.y in 0f..size.height.toFloat())
                            stops[(5 * p.x / size.width).toInt().coerceIn(0, 4)] else null
                        down.consume()
                        try {
                            at(down.position)?.let { s.preview(base.with(control, it)) }
                            while (true) {
                                val motion = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                                if (motion.isConsumed) break
                                val stop = at(motion.position)
                                motion.consume()
                                if (!motion.pressed) {
                                    if (stop != null) s.commit(base.with(control, stop))
                                    break
                                }
                                if (stop != null) s.preview(base.with(control, stop)) else s.cancelPreview()
                            }
                        } finally { s.cancelPreview() }
                    }
                },
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            stops.forEach { stop ->
                val bmp = crops[stop]
                val current = abs(value - stop) < control.fineStep * .6
                Column(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(3.dp))
                        .background(palette.well)
                        .proofBorder(current)
                        .semantics {
                            role = Role.Button
                            selected = current
                            contentDescription = control.title + " " + control.format(stop)
                            onClick { s.commit(base.with(control, stop)); true }
                        },
                ) {
                    if (bmp != null) {
                        DetailCrop(bmp, s.point, Modifier.weight(1f).fillMaxWidth())
                        if (secondary != null) {
                            Spacer(Modifier.height(1.dp).background(palette.wellSignal))
                            DetailCrop(bmp, secondary, Modifier.weight(1f).fillMaxWidth())
                        }
                    }
                }
            }
        }
    }
    Column(
        Modifier
            .fillMaxWidth()
            .background(palette.rail)
            .padding(horizontal = 8.dp)
            .height(if (shallow) 30.dp else 38.dp)
            .pointerInput(stops, control, base) {
                awaitEachGesture {
                    fun finish(x: Float): ScanFinish {
                        val fraction = ((x / size.width - .1f) / .8f).coerceIn(0f, 1f)
                        return base.with(control, stops.first() + fraction * (stops.last() - stops.first()))
                    }
                    val down = awaitFirstDown()
                    down.consume()
                    try {
                        s.preview(finish(down.position.x))
                        while (true) {
                            val touch = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            if (touch.isConsumed) break
                            val next = finish(touch.position.x)
                            touch.consume()
                            if (!touch.pressed) { s.commit(next); break }
                            s.preview(next)
                        }
                    } finally { s.cancelPreview() }
                }
            }
            .testTag("scan-ruler"),
    ) {
        Canvas(Modifier.weight(1f).fillMaxWidth()) {
            val delta = size.width * .8f
            for (i in 0..40) {
                val x = size.width * .1f + i * delta / 40
                val maj = i % 10 == 0
                val mid = !maj && i % 5 == 0
                drawLine(
                    palette.ink.copy(alpha = if (maj) 0.78f else if (mid) 0.42f else 0.22f),
                    Offset(x, 3.dp.toPx()),
                    Offset(x, size.height * if (maj) .92f else if (mid) .62f else .42f),
                    strokeWidth = 1.dp.toPx(),
                )
            }
            val x = size.width * .1f + delta * ((value - stops.first()) / (stops.last() - stops.first())).toFloat()
            val capHalf = 3.5.dp.toPx()
            val chevron = Path().apply {
                moveTo(x - capHalf, 0f)
                lineTo(x + capHalf, 0f)
                lineTo(x, 4.5.dp.toPx())
                close()
            }
            drawPath(chevron, palette.signal)
            drawLine(palette.signal, Offset(x, 3.dp.toPx()), Offset(x, size.height), 1.6.dp.toPx())
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 3.dp)) {
            stops.forEach { stop ->
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Text(
                        control.format(stop, compact = true),
                        fontSize = 9.5.sp,
                        lineHeight = 12.sp,
                        maxLines = 1,
                        fontWeight = if (abs(stop - value) < control.fineStep * .6) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (abs(stop - value) < control.fineStep * .6) palette.ink else palette.ink2,
                        fontFamily = FontFamily.Monospace,
                    )
                }
            }
        }
    }
}
