package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.delay
import studio.filmcomputer.android.core.*
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.isSpecified
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

@Composable
internal fun ScanStage(
    engine: DarkroomEngine, frame: Frame, s: ScanState, shallow: Boolean, modifier: Modifier,
) {
    val grid = s.mode == ScanMode.OUTPUTS
    val strip = !grid && s.mode != ScanMode.PINNED && !s.collapsed && s.tab != ScanTab.INSPECT
    val modes = listOfNotNull(
        ScanMode.ADJUSTED, ScanMode.ORIGINAL, ScanMode.WIPE,
        if (s.stock.paper) ScanMode.OUTPUTS else ScanMode.LIGHTBOX,
        ScanMode.PINNED.takeIf { s.pinned != null },
    )
    Column(modifier) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).horizontalScroll(rememberScrollState())) {
                modes.forEach { mode ->
                    val selected = s.mode == mode
                    ScanTextButton(mode.title, selected, Modifier.testTag("scan-compare-" + mode.name.lowercase())
                        .drawUnderline(selected)) { s.select(mode) }
                }
            }
            IconButton({ s.collapsed = !s.collapsed }, Modifier.size(36.dp)) {
                Icon(if (s.collapsed) Icons.Default.FullscreenExit else Icons.Default.Fullscreen,
                    if (s.collapsed) "Show controls" else "Hide controls", Modifier.size(19.dp))
            }
        }
        HairlineDivider()
        if (grid) OutputGrid(engine, frame, s) else {
            var tileAspect by remember { mutableFloatStateOf(1.5f) }
            ScanPhoto(engine, frame, s, if (strip) tileAspect else null,
                Modifier.weight(1f).fillMaxWidth().background(s.surround))
            HairlineDivider()
            if (s.mode == ScanMode.PINNED && !s.bypass) {
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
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
            Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (strip) {
                    Row(Modifier.weight(1f).heightIn(min = 36.dp).clickable { s.numeric = s.active }
                        .padding(horizontal = 4.dp).testTag("scan-active-numeric"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(s.active.shortTitle, fontSize = 12.sp, maxLines = 1, fontWeight = FontWeight.Medium,
                            overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                        Text("  " + s.active.format(s.finish.value(s.active)), fontFamily = FontFamily.Monospace,
                            fontSize = 12.sp, color = FcColors.Marker, maxLines = 1)
                    }
                } else {
                    Text(s.outputTitle,
                        Modifier.weight(1f).padding(start = 6.dp), maxLines = 1, overflow = TextOverflow.Ellipsis,
                        fontSize = 12.sp, color = FcColors.Silver)
                }
                ScanTextButton("Fit", !s.actualPixels && !s.transform.isZoomed) {
                    s.actualPixels = false
                    s.transform = StageTransform()
                }
                ScanTextButton("1:1", s.actualPixels) {
                    s.clipping = false
                    s.maskZone = -1
                    s.actualPixels = true
                    s.loupe = false
                    s.transform = StageTransform()
                    s.ensureCanvas()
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

private fun Modifier.drawUnderline(selected: Boolean): Modifier = drawBehind {
    if (selected) drawLine(FcColors.Marker, Offset(0f, size.height), Offset(size.width, size.height), 3.dp.toPx())
}

@Composable
private fun OutputGrid(engine: DarkroomEngine, frame: Frame, s: ScanState) {
    Column(Modifier.fillMaxSize().padding(horizontal = 7.dp, vertical = 3.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(Modifier.horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically) {
            ScanTextButton("Same settings", !s.savedFinishes) { s.savedFinishes = false }
            ScanTextButton("Saved finishes", s.savedFinishes) { s.savedFinishes = true }
            ScanTextButton(if (s.linkedDetail) "Full frame" else "Linked detail", s.linkedDetail) {
                s.linkedDetail = !s.linkedDetail
            }
        }
        PrintPaper.entries.chunked(2).forEach { row ->
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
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
                    Column(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(7.dp))
                        .background(FcColors.Panel).border(1.dp, if (chosen) FcColors.Marker else FcColors.Rule,
                            RoundedCornerShape(7.dp)).semantics { selected = chosen }
                        .clickable(role = Role.Button) { s.choose(paper) }.padding(4.dp)) {
                        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                            val bmp = thumb
                            if (bmp == null) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                            else if (s.linkedDetail) DetailCrop(bmp, s.point, Modifier.fillMaxSize())
                            else Image(bmp.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                        }
                        Text(paper.label + if (chosen) "  ✓" else "", color = if (chosen) FcColors.Marker else FcColors.Ink,
                            fontWeight = FontWeight.Medium, fontSize = 12.sp, maxLines = 1, modifier = Modifier.padding(4.dp))
                    }
                }
            }
        }
    }
}

private fun Rect.normalized(p: Offset) = Offset(((p.x - left) / width).coerceIn(0f, 1f),
    ((p.y - top) / height).coerceIn(0f, 1f))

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
    drawImage(bitmap.asImageBitmap(), dstOffset = IntOffset(area.left.roundToInt(), area.top.roundToInt()),
        dstSize = IntSize(area.width.roundToInt().coerceAtLeast(1), area.height.roundToInt().coerceAtLeast(1)),
        filterQuality = FilterQuality.Medium)
}

private fun DrawScope.bracket(photo: Rect, p: Offset, tileAspect: Float, color: Color) {
    if (photo.isEmpty || tileAspect <= 0f) return
    val unit = detailBox(p, photo.width / photo.height, tileAspect)
    val crop = Rect(photo.at(unit.topLeft), photo.at(unit.bottomRight))
    val arm = min(12.dp.toPx(), crop.size.minDimension * .30f)
    for (x in listOf(crop.left, crop.right)) for (y in listOf(crop.top, crop.bottom)) {
        val corner = Offset(x, y)
        val dx = Offset(if (x == crop.left) arm else -arm, 0f)
        val dy = Offset(0f, if (y == crop.top) arm else -arm)
        for (d in listOf(dx, dy)) {
            drawLine(Color.Black.copy(.6f), corner, corner + d, 3.dp.toPx())
            drawLine(color, corner, corner + d, 1.5.dp.toPx())
        }
    }
}

/** Both panes share pan and magnification. Each image keeps its own framing. */
@Composable
private fun PinnedPair(s: ScanState, proof: Bitmap?, modifier: Modifier) {
    @Composable fun pane(bmp: Bitmap?, title: String, area: Modifier) {
        Box(area.clipToBounds().pointerInput(bmp, s.pinLayout) {
            if (bmp == null) return@pointerInput
            detectTransformGestures { centroid, pan, zoom, _ ->
                s.transform = PhotoStageGeometry.applyTransform(s.transform, zoom, pan.x, pan.y,
                    centroid.x, centroid.y, size.width.toFloat(), size.height.toFloat(),
                    bmp.width.toFloat(), bmp.height.toFloat())
            }
        }, contentAlignment = Alignment.Center) {
            if (bmp == null) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            } else {
                Image(bmp.asImageBitmap(), title, Modifier.fillMaxSize().graphicsLayer {
                    scaleX = s.transform.scale
                    scaleY = s.transform.scale
                    translationX = s.transform.offsetX
                    translationY = s.transform.offsetY
                }, contentScale = ContentScale.Fit)
            }
            Text(title, Modifier.align(Alignment.TopStart).padding(6.dp)
                .background(Color.Black.copy(.68f), RoundedCornerShape(5.dp)).padding(5.dp),
                fontSize = 11.sp, color = FcColors.Ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    val name = "Pinned · " + s.pinName
    val working = "Adjusted · " + s.outputTitle
    if (s.pinLayout == PinnedLayout.SIDE) {
        Row(modifier) {
            pane(proof, name, Modifier.weight(1f).fillMaxHeight())
            VerticalDivider(color = FcColors.Rule)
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
        native = s.render { engine.renderScanDetail(frame, nativeEdit, decision, s.point.x, s.point.y,
            if (actual) viewport.width else lensSize, if (actual) viewport.height else lensSize) }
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
    val rect = Rect(center.x - w*fit/2, center.y - h*fit/2, center.x + w*fit/2, center.y + h*fit/2)
    val currentRect by rememberUpdatedState(rect)
    Box(modifier.clipToBounds().onSizeChanged { viewport = it }, contentAlignment = Alignment.Center) {
        if (main == null || (wipe && comparison == null)) {
            CircularProgressIndicator(Modifier.size(23.dp), strokeWidth = 2.dp)
        }
        Canvas(Modifier.fillMaxSize().semantics { contentDescription = "Finish photograph" }
            .pointerInput(wipe, actual, w, h) {
                detectTapGestures(
                    onDoubleTap = { p ->
                        s.actualPixels = false
                        s.transform = PhotoStageGeometry.toggleDoubleTap(s.transform, p.x, p.y,
                            size.width.toFloat(), size.height.toFloat(), w, h)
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
                                if (centroid.isSpecified) s.transform = PhotoStageGeometry.applyTransform(
                                    s.transform, event.calculateZoom(), event.calculatePan().x, event.calculatePan().y,
                                    centroid.x, centroid.y, size.width.toFloat(), size.height.toFloat(), w, h)
                            }
                            wipe -> s.split = pos.x.coerceIn(.02f, .98f)
                            actual -> s.point = Offset((s.point.x - delta.x / pixels.w).coerceIn(0f, 1f),
                                (s.point.y - delta.y / pixels.h).coerceIn(0f, 1f))
                            isSecond && !s.loupe -> { s.second = pos; s.placingSecond = false }
                            else -> s.point = pos
                        }
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                }
            }) {
            val image = native
            if (actual && image != null) {
                drawImage(image.asImageBitmap(), Offset((size.width - image.width) / 2, (size.height - image.height) / 2))
            } else if (main != null) {
                paint(main, rect)
                val other = comparison
                if (wipe && other != null) {
                    val x = rect.left + s.split * rect.width
                    clipRect(rect.left, rect.top, x, rect.bottom) { paint(other, rect) }
                    drawLine(Color.White, Offset(x, rect.top), Offset(x, rect.bottom), 2.dp.toPx())
                    drawCircle(FcColors.Marker, 8.dp.toPx(), Offset(x, rect.center.y))
                } else if (tileAspect != null) {
                    bracket(rect, s.point, tileAspect, Color.White)
                    s.second?.let { bracket(rect, it, tileAspect, FcColors.Marker) }
                }
                if (loupe && image != null) {
                    val at = Offset(if (s.point.x < .5f) size.width - image.width - 6.dp.toPx() else 6.dp.toPx(), 6.dp.toPx())
                    drawImage(image.asImageBitmap(), at)
                    drawRect(FcColors.Marker, at, androidx.compose.ui.geometry.Size(image.width.toFloat(), image.height.toFloat()),
                        style = Stroke(1.dp.toPx()))
                    drawCircle(FcColors.Marker, 9.dp.toPx(), rect.at(s.point), style = Stroke(2.dp.toPx()))
                }
            }
        }
        val message = when {
            s.sampling -> "Tap a neutral area"
            s.placingSecond -> "Tap to place the second crop"
            s.bypass -> "Bypass"
            s.clipping -> "Clipping"
            wipe -> if (mode == ScanMode.PINNED) "Pinned   /   Adjusted" else "Original   /   Adjusted"
            actual -> if (native == null) "Loading detail…" else "Native 1:1"
            else -> null
        }
        if (message != null) Text(message, Modifier.align(Alignment.TopStart).padding(7.dp)
            .background(Color.Black.copy(.73f), RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 4.dp),
            fontSize = 11.sp, color = Color.White)
    }
}
@Composable
internal fun DetailCrop(bmp: Bitmap, point: Offset, modifier: Modifier, fraction: Float = .17f) {
    Canvas(modifier.clipToBounds()) {
        // Rotation and the software keyboard can collapse a tile for a frame.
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
    LaunchedEffect(s.draft, stops, control, decision) {
        if (decision == null) return@LaunchedEffect
        delay(60)
        // Keep matching tiles visible as the new selection settles.
        crops.keys.toList().filterNot { it in stops }.forEach { crops.remove(it) }
        // Prioritize the selected stop. One shared developed frame serves all five.
        for (stop in stops.sortedBy { abs(it - base.value(control)) }) {
            val trial = s.live(base.with(control, stop))
            val bitmap = s.render { engine.renderScanPreview(frame, trial, decision, 720)?.bitmap }
            if (bitmap != null) crops[stop] = bitmap
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
        val height = if (shallow) (if (secondary != null) 56.dp else 40.dp)
            else (maxWidth * if (secondary == null) .13f else .19f).coerceIn(42.dp, 110.dp)
        val aspect = ((maxWidth - 12.dp) / 5) / (if (secondary == null) height else (height - 1.dp) / 2)
        SideEffect { onAspect(aspect) }
        Row(Modifier.fillMaxWidth().height(height).pointerInput(stops, control, base) {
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
        }, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            stops.forEach { stop ->
                val bmp = crops[stop]
                val current = abs(value - stop) < control.fineStep * .6
                Column(Modifier.weight(1f).fillMaxHeight().background(FcColors.Panel)
                    .proofBorder(current).semantics {
                        role = Role.Button
                        selected = current
                        contentDescription = control.title + " " + control.format(stop)
                        onClick { s.commit(base.with(control, stop)); true }
                    }) {
                    if (bmp != null) {
                        DetailCrop(bmp, s.point, Modifier.weight(1f).fillMaxWidth())
                        if (secondary != null) {
                            Spacer(Modifier.height(1.dp).background(FcColors.Marker))
                            DetailCrop(bmp, secondary, Modifier.weight(1f).fillMaxWidth())
                        }
                    }
                }
            }
        }
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp).height(if (shallow) 29.dp else 38.dp)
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
        }.testTag("scan-ruler")) {
        Canvas(Modifier.weight(1f).fillMaxWidth()) {
            val delta = size.width * .8f
            for (i in 0..40) {
                val x = size.width * .1f + i * delta / 40
                drawLine(if (i % 10 == 0) FcColors.Silver else FcColors.SilverDim,
                    Offset(x, 2.dp.toPx()), Offset(x, size.height * if (i % 10 == 0) .94f else .42f))
            }
            val x = size.width * .1f + delta * ((value - stops.first()) / (stops.last() - stops.first())).toFloat()
            drawLine(FcColors.Marker, Offset(x, 0f), Offset(x, size.height), 2.dp.toPx())
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 3.dp)) {
            stops.forEach { stop ->
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Text(control.format(stop, compact = true), fontSize = 10.sp, lineHeight = 12.sp,
                        maxLines = 1, color = if (abs(stop - value) < control.fineStep * .6) FcColors.Ink else FcColors.Silver,
                        fontFamily = FontFamily.Monospace)
                }
            }
        }
    }
}
