package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Compare
import androidx.compose.material.icons.filled.Crop
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.OutlinedFlag
import androidx.compose.material.icons.filled.ViewColumn
import androidx.compose.material.icons.filled.ViewSidebar
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.LensFilter
import java.util.Locale
import kotlin.math.abs

enum class ActiveSheet {
    NONE, STOCK_FINISH, STOCK_LAB, LAB_TECH, TEST_STRIPS, CROP, EXPORT, FILTER_DATA
}

@Composable
fun DevelopScreen(vm: AppViewModel, frameId: String, scopeIds: List<String>) {
    val frame = vm.frameById(frameId)
    val catalog = vm.catalog
    if (frame == null || catalog == null) {
        LaunchedEffect(Unit) { vm.route = Route.Library }
        return
    }
    val haptic = LocalHapticFeedback.current
    val edit = vm.editFor(frame)
    val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
    val roll = vm.index.rollFor(frame.id)
    val posInScope = scopeIds.indexOf(frameId).coerceAtLeast(0)

    var sheet by remember { mutableStateOf(ActiveSheet.NONE) }
    var filterDataFocus by remember { mutableStateOf(LensFilter.WARM_LIGHT) }
    var showFilmstrip by remember { mutableStateOf(false) }
    var showSplitDetail by remember { mutableStateOf(false) }
    var immersive by remember { mutableStateOf(false) }
    var compareMode by remember { mutableStateOf(0) } // 0 = off, 1 = neutral wipe, 2 = lab-off wipe
    var wipeFraction by remember { mutableFloatStateOf(0.5f) }
    var scale by remember(frameId) { mutableFloatStateOf(1f) }
    var offset by remember(frameId) { mutableStateOf(Offset.Zero) }
    var inspectPoint by remember(frameId) { mutableStateOf(Offset(0.5f, 0.5f)) }
    var showNumericDialog by remember { mutableStateOf(false) }
    var auditionVal by remember(frameId, vm.activeAxis) { mutableStateOf<Double?>(null) }

    val picked = frame.id in vm.index.picks
    val availableControls = stock.controls
    if (vm.activeAxis !in availableControls) vm.activeAxis = Control.EXPOSURE
    val axis = vm.activeAxis
    val currentVal = edit.offset(axis)
    val displayVal = auditionVal ?: currentVal
    val center = axis.alignCenter(vm.stripCenters[axis], displayVal)
    val stops = axis.stops(center, displayVal)

    LaunchedEffect(frame.id, compareMode, edit) {
        if (compareMode != 0) vm.renderCompareTarget(frame, edit, neutral = compareMode == 1)
    }

    val stockSpec = remember(stock, edit, roll) {
        buildString {
            if (stock.id == "neutral") {
                append("sRGB")
            } else {
                append(stock.family)
                append("  /  ${edit.finish.gateMm.toInt()} mm")
                if (edit.virtual == null && stock.underReview) append("  Review")
            }
            edit.lens?.let { append("  ${it.code}") }
            if (edit.oneLight) append("  1L")
            stock.outputBadge(edit.paper, catalog)?.let { append("  $it") }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (immersive) Color.Black else FcColors.Surround)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        // Minimal darkroom top bar
        if (!immersive) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(48.dp)
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { vm.route = Route.Library }, modifier = Modifier.size(40.dp)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Library", tint = FcColors.Silver, modifier = Modifier.size(20.dp))
                }

                // Frame counter pill -> swaps deck to filmstrip
                Text(
                    text = String.format(Locale.US, "%02d / %02d", posInScope + 1, scopeIds.size.coerceAtLeast(1)),
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    color = if (showFilmstrip) FcColors.Marker else FcColors.Silver,
                    modifier = Modifier
                        .clickable { showFilmstrip = !showFilmstrip }
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )

                Spacer(Modifier.weight(1f))

                IconButton(onClick = { vm.undo(frame) }, enabled = vm.canUndo(frame.id), modifier = Modifier.size(34.dp)) {
                    Icon(Icons.AutoMirrored.Filled.Undo, "Undo", tint = if (vm.canUndo(frame.id)) FcColors.Silver else FcColors.Silver.copy(0.22f), modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { vm.redo(frame) }, enabled = vm.canRedo(frame.id), modifier = Modifier.size(34.dp)) {
                    Icon(Icons.AutoMirrored.Filled.Redo, "Redo", tint = if (vm.canRedo(frame.id)) FcColors.Silver else FcColors.Silver.copy(0.22f), modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = {
                    compareMode = (compareMode + 1) % 3
                }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.Compare, "Compare", tint = if (compareMode != 0) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { sheet = ActiveSheet.TEST_STRIPS }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.ViewColumn, "Test strips", tint = FcColors.Silver, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { sheet = ActiveSheet.CROP }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.Crop, "Crop", tint = if (edit.crop != null) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { vm.togglePick(frame.id) }, modifier = Modifier.size(34.dp)) {
                    Icon(if (picked) Icons.Default.Flag else Icons.Default.OutlinedFlag, "Pick", tint = if (picked) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { vm.openCamera(fromEdit = edit) }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.CameraAlt, "Shoot this stock", tint = FcColors.Marker, modifier = Modifier.size(18.dp))
                }
                IconButton(onClick = { sheet = ActiveSheet.EXPORT }, modifier = Modifier.size(36.dp)) {
                    Icon(Icons.Default.IosShare, "Export", tint = FcColors.Ink, modifier = Modifier.size(19.dp))
                }
            }
            HairlineDivider()
        }

        // Light Table photograph stage
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .background(if (immersive) Color.Black else FcColors.Surround)
                .padding(horizontal = if (immersive) 0.dp else 10.dp, vertical = if (immersive) 0.dp else 8.dp)
                .clipToBounds()
                .pointerInput(frameId) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 32f)
                        scale = nextScale
                        offset = if (nextScale <= 1.01f) Offset.Zero else offset + pan
                    }
                }
                .pointerInput(frameId) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.05f) {
                                scale = 1f; offset = Offset.Zero
                            } else {
                                scale = 3f
                            }
                        },
                        onTap = { pt ->
                            if (showSplitDetail || sheet == ActiveSheet.LAB_TECH) {
                                inspectPoint = Offset(
                                    (pt.x / size.width.coerceAtLeast(1)).coerceIn(0.05f, 0.95f),
                                    (pt.y / size.height.coerceAtLeast(1)).coerceIn(0.05f, 0.95f),
                                )
                            } else {
                                immersive = !immersive
                            }
                        },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            val preview = vm.activePreview
            if (preview != null) {
                LensRevealImage(
                    bitmap = preview,
                    lens = edit.lens,
                    frameKey = frame.id,
                    contentDescription = frame.name,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            scaleX = scale
                            scaleY = scale
                            translationX = offset.x
                            translationY = offset.y
                        },
                )

                // Compare wipe overlay
                if (compareMode != 0 && vm.compareBitmap != null) {
                    val cmp = vm.compareBitmap!!
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .fillMaxWidth(wipeFraction)
                            .align(Alignment.CenterStart)
                            .clipToBounds(),
                    ) {
                        Image(cmp.asImageBitmap(), "Compare", contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
                    }
                    Canvas(
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(compareMode) {
                                detectDragGestures { change, _ ->
                                    wipeFraction = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0.05f, 0.95f)
                                }
                            },
                    ) {
                        val x = size.width * wipeFraction
                        drawLine(FcColors.Marker, Offset(x, 0f), Offset(x, size.height), strokeWidth = 2.dp.toPx())
                    }
                    Text(
                        if (compareMode == 1) "NEUTRAL  |  PRINT" else "LAB OFF  |  PRINT",
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 0.8.sp,
                        color = FcColors.Ink,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = 6.dp)
                            .background(Color.Black.copy(0.72f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }

                // Precision inspection brackets (for detail loupe / Lab Tech spot-meter)
                if (showSplitDetail || sheet == ActiveSheet.LAB_TECH) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val cx = size.width * inspectPoint.x
                        val cy = size.height * inspectPoint.y
                        val half = 24.dp.toPx()
                        val arm = 8.dp.toPx()
                        val stroke = 1.8.dp.toPx()
                        // Corner brackets (matching Film Computer loupe mark)
                        drawLine(FcColors.Marker, Offset(cx - half, cy - half), Offset(cx - half + arm, cy - half), stroke)
                        drawLine(FcColors.Marker, Offset(cx - half, cy - half), Offset(cx - half, cy - half + arm), stroke)
                        drawLine(FcColors.Marker, Offset(cx + half, cy - half), Offset(cx + half - arm, cy - half), stroke)
                        drawLine(FcColors.Marker, Offset(cx + half, cy - half), Offset(cx + half, cy - half + arm), stroke)
                        drawLine(FcColors.Marker, Offset(cx - half, cy + half), Offset(cx - half + arm, cy + half), stroke)
                        drawLine(FcColors.Marker, Offset(cx - half, cy + half), Offset(cx - half, cy + half - arm), stroke)
                        drawLine(FcColors.Marker, Offset(cx + half, cy + half), Offset(cx + half - arm, cy + half), stroke)
                        drawLine(FcColors.Marker, Offset(cx + half, cy + half), Offset(cx + half, cy + half - arm), stroke)
                    }
                }
            } else {
                CircularProgressIndicator(color = FcColors.Marker, strokeWidth = 1.5.dp, modifier = Modifier.size(22.dp))
            }

            if (vm.isRendering && preview != null) {
                CircularProgressIndicator(
                    color = FcColors.Marker,
                    strokeWidth = 1.5.dp,
                    modifier = Modifier.align(Alignment.TopEnd).padding(8.dp).size(14.dp),
                )
            }

            // Minimal inspection readout (Fit / 1:1 / Split Detail)
            if (!immersive) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(4.dp)
                        .background(Color.Black.copy(0.68f))
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "Fit",
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (scale <= 1.05f) FcColors.Ink else FcColors.SilverDim,
                        modifier = Modifier.clickable { scale = 1f; offset = Offset.Zero },
                    )
                    Text(
                        if (scale > 1.05f) String.format(Locale.US, "%.1f×", scale) else "1:1",
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (scale > 1.05f) FcColors.Marker else FcColors.SilverDim,
                        modifier = Modifier.clickable {
                            if (scale > 1.05f) { scale = 1f; offset = Offset.Zero } else { scale = 3f }
                        },
                    )
                    Icon(
                        Icons.Default.ViewSidebar,
                        "Detail loupe",
                        tint = if (showSplitDetail) FcColors.Marker else FcColors.SilverDim,
                        modifier = Modifier.size(15.dp).clickable { showSplitDetail = !showSplitDetail },
                    )
                }
            }
        }

        // Optional split detail loupe (hidden by default, matching Mac/iPad)
        if (!immersive && showSplitDetail && vm.activePreview != null) {
            val bmp = vm.activePreview!!
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(96.dp)
                    .padding(horizontal = 10.dp)
                    .border(0.5.dp, FcColors.Rule)
                    .clipToBounds(),
            ) {
                Image(
                    bmp.asImageBitmap(),
                    "Detail",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            scaleX = 4f
                            scaleY = 4f
                            translationX = (0.5f - inspectPoint.x) * bmp.width * 0.6f
                            translationY = (0.5f - inspectPoint.y) * bmp.height * 0.6f
                        },
                )
                Text(
                    "DETAIL · 4×",
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.8.sp,
                    color = FcColors.Marker,
                    modifier = Modifier.padding(6.dp).background(Color.Black.copy(0.65f)).padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
            Spacer(Modifier.height(6.dp))
        }

        // Precision VisualScale + Deck (matching native/iPad/Sources/Deck.swift & Scale.swift)
        if (!immersive) {
            HairlineDivider(Modifier.padding(horizontal = 12.dp))

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(FcColors.Surround)
                    .padding(horizontal = 12.dp, vertical = 4.dp),
            ) {
                if (showFilmstrip) {
                    LazyRow(
                        contentPadding = PaddingValues(vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.height(148.dp),
                    ) {
                        itemsIndexed(scopeIds, key = { _, id -> id }) { idx, id ->
                            val f = vm.frameById(id) ?: return@itemsIndexed
                            LaunchedEffect(id) { vm.ensureThumb(f) }
                            val bmp = vm.thumbs[id]
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.clickable { vm.openDevelop(id, scopeIds); showFilmstrip = false },
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(width = 82.dp, height = 108.dp)
                                        .background(FcColors.Panel)
                                        .border(if (id == frameId) 2.dp else 0.5.dp, if (id == frameId) FcColors.Marker else FcColors.Rule),
                                ) {
                                    bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                                }
                                Spacer(Modifier.height(3.dp))
                                Text(
                                    String.format(Locale.US, "%02d", idx + 1),
                                    fontSize = 10.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (id == frameId) FcColors.Marker else FcColors.SilverDim,
                                )
                            }
                        }
                    }
                } else {
                    // 1. Control axis headers (tap active axis for numeric precision entry!)
                    Row(modifier = Modifier.fillMaxWidth()) {
                        availableControls.forEach { c ->
                            val active = axis == c
                            val valNum = if (active) displayVal else edit.offset(c)
                            val pinned = c in edit.pins
                            Column(
                                modifier = Modifier
                                    .weight(1f)
                                    .clickable {
                                        if (active) showNumericDialog = true
                                        else {
                                            vm.activeAxis = c
                                            auditionVal = null
                                            vm.scheduleStripRender(frame, edit)
                                        }
                                    }
                                    .padding(vertical = 5.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text(
                                    c.displayName,
                                    fontSize = 12.sp,
                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                    color = if (active) FcColors.Ink else FcColors.Silver,
                                )
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                                    if (c == Control.EXPOSURE && edit.autoExposure) {
                                        Text("Auto", fontSize = 9.sp, color = FcColors.Marker)
                                    }
                                    if (pinned) {
                                        Icon(Icons.Default.Lock, null, tint = if (active) FcColors.Marker else FcColors.SilverDim, modifier = Modifier.size(9.dp))
                                    }
                                    Text(
                                        c.label(valNum, unit = active && c == Control.EXPOSURE),
                                        fontSize = 11.sp,
                                        fontFamily = FontFamily.Monospace,
                                        color = if (active) FcColors.Marker else FcColors.SilverDim,
                                    )
                                }
                            }
                        }
                    }

                    // 2. Five linked proof crops with sweep-to-audition gesture (matching Scale.swift)
                    val tiles = if (vm.stripBitmaps.size == 5) vm.stripBitmaps else stops.map { it to null }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .pointerInput(frame.id, axis, stops) {
                                var swept: Double? = null
                                detectHorizontalDragGestures(
                                    onHorizontalDrag = { change, _ ->
                                        val idx = ((change.position.x / size.width.coerceAtLeast(1)) * 5).toInt().coerceIn(0, 4)
                                        val candidate = tiles.getOrNull(idx)?.first
                                        if (candidate != null && candidate != swept) {
                                            swept = candidate
                                            auditionVal = candidate
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        }
                                    },
                                    onDragEnd = {
                                        val commit = swept
                                        auditionVal = null
                                        if (commit != null) {
                                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to commit)) }
                                        }
                                    },
                                    onDragCancel = { auditionVal = null },
                                )
                            },
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        tiles.forEach { (stopVal, bmp) ->
                            val isCurrent = abs(stopVal - displayVal) < 0.005
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .aspectRatio(1.18f)
                                    .background(FcColors.Panel)
                                    .border(if (isCurrent) 2.dp else 0.5.dp, if (isCurrent) FcColors.Marker else FcColors.Rule)
                                    .clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to stopVal)) }
                                    },
                            ) {
                                bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                            }
                        }
                    }

                    // 3. Calibrated 41-tick precision ruler + orange diamond ◆
                    DarkroomRuler(
                        axis = axis,
                        stops = stops,
                        value = displayVal,
                        onPreview = { v -> auditionVal = v },
                        onCommit = { v ->
                            auditionVal = null
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to v)) }
                        },
                        onStep = { dir ->
                            val next = axis.bounded(currentVal + dir * axis.step, currentVal)
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to next)) }
                        },
                    )

                    // 4. Full-range rail showing active 5-crop window
                    DarkroomRangeTrack(
                        axis = axis,
                        stops = stops,
                        value = displayVal,
                        onPreview = { v -> auditionVal = v },
                        onCommit = { v ->
                            auditionVal = null
                            vm.stripCenters[axis] = axis.center(v)
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to v)) }
                        },
                    )
                }

                Spacer(Modifier.height(4.dp))
                HairlineDivider()

                // 5. Signature Film Computer Deck Row (Stock + vertical orange bar | Lab Tech readout)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(64.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Left: Stock badge (exact Deck.swift visual signature!)
                    Row(
                        modifier = Modifier
                            .weight(1.08f)
                            .fillMaxHeight()
                            .clickable { sheet = ActiveSheet.STOCK_FINISH }
                            .padding(end = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .width(3.5.dp)
                                .height(40.dp)
                                .background(FcColors.Marker),
                        )
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(
                                    edit.stockName(catalog),
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    letterSpacing = (-0.4).sp,
                                    color = FcColors.Ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Icon(Icons.Default.KeyboardArrowDown, null, tint = FcColors.Silver, modifier = Modifier.size(14.dp))
                            }
                            Text(
                                stockSpec,
                                fontSize = 10.sp,
                                fontFamily = FontFamily.Monospace,
                                color = FcColors.SilverDim,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    // Vertical hairline divider
                    Box(modifier = Modifier.width(0.5.dp).height(42.dp).background(FcColors.Rule))

                    // Right: Lab Tech status dot + live Manual / Lab / Total figures
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .clickable { sheet = ActiveSheet.LAB_TECH }
                            .padding(start = 10.dp),
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("Lab Tech", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                            Box(
                                modifier = Modifier
                                    .size(9.dp)
                                    .clip(CircleShape)
                                    .background(if (edit.assisted && stock.id != "neutral") FcColors.Marker else Color.Transparent)
                                    .border(1.dp, if (edit.assisted && stock.id != "neutral") Color.Transparent else FcColors.Silver, CircleShape),
                            )
                            if (!edit.assisted) {
                                Text("Off", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                            }
                        }
                        Spacer(Modifier.height(4.dp))
                        val labDelta = edit.contribution(axis, vm.activeDecision)
                        val total = displayVal + labDelta
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            DeckFigure("MAN", axis.label(displayVal), false)
                            DeckFigure("LAB", axis.label(labDelta), false)
                            DeckFigure("TOT", axis.label(total), true)
                        }
                    }
                }
            }
        }
    }

    if (showNumericDialog) {
        var text by remember { mutableStateOf(String.format(Locale.US, "%.2f", currentVal)) }
        AlertDialog(
            onDismissRequest = { showNumericDialog = false },
            containerColor = FcColors.Panel,
            title = { Text(axis.displayName) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    OutlinedTextField(
                        value = text,
                        onValueChange = { text = it },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                        singleLine = true,
                        suffix = { if (axis.ev) Text("EV") },
                    )
                    if (axis == Control.EXPOSURE && frame.isRaw(catalog)) {
                        AutoExposureControl(edit.autoExposure) { on -> vm.updateEdit(frame) { it.withAutoExposure(on) } }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    text.toDoubleOrNull()?.let { v ->
                        val b = axis.bounded(v, currentVal)
                        vm.stripCenters[axis] = axis.center(b)
                        vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to b)) }
                    }
                    showNumericDialog = false
                }) { Text("Apply", color = FcColors.Marker) }
            },
            dismissButton = {
                TextButton(onClick = {
                    vm.stripCenters[axis] = 0.0
                    vm.updateEdit(frame) { it.copy(manual = it.manual - axis) }
                    showNumericDialog = false
                }) { Text("Reset") }
            },
        )
    }

    when (sheet) {
        ActiveSheet.NONE -> {}
        ActiveSheet.STOCK_FINISH -> StockAndFinishSheet(
            vm = vm,
            edit = edit,
            frame = frame,
            isRaw = frame.isRaw(catalog),
            onUpdateEdit = { fn -> vm.updateEdit(frame, transform = fn) },
            onOpenStockLab = { sheet = ActiveSheet.STOCK_LAB },
            onOpenFilterData = { f -> filterDataFocus = f; sheet = ActiveSheet.FILTER_DATA },
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.FILTER_DATA -> FilterDataSheetModal(
            initialFilter = filterDataFocus,
            mounted = edit.lens,
            onMount = { l -> vm.updateEdit(frame) { it.withLens(l) } },
            onDismiss = { sheet = ActiveSheet.STOCK_FINISH },
        )
        ActiveSheet.STOCK_LAB -> StockLabSheet(
            vm = vm,
            frame = frame,
            edit = edit,
            onApply = { virtual ->
                vm.updateEdit(frame) { it.copy(virtual = virtual, frozen = null) }
                sheet = ActiveSheet.NONE
            },
            onDismiss = { sheet = ActiveSheet.STOCK_FINISH },
        )
        ActiveSheet.LAB_TECH -> LabTechSheet(
            vm = vm,
            frame = frame,
            edit = edit,
            inspectPoint = inspectPoint,
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.TEST_STRIPS -> TestStripsSheet(
            vm = vm,
            frame = frame,
            edit = edit,
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.CROP -> CropEditorModal(
            vm = vm,
            frame = frame,
            edit = edit,
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.EXPORT -> ExportSheet(
            vm = vm,
            frame = frame,
            edit = edit,
            onDismiss = { sheet = ActiveSheet.NONE },
        )
    }
}

@Composable
private fun DeckFigure(label: String, value: String, emphasized: Boolean) {
    Column {
        Text(label, fontSize = 8.sp, fontFamily = FontFamily.Monospace, letterSpacing = 0.6.sp, color = FcColors.SilverDim)
        Text(
            value,
            fontSize = 11.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = if (emphasized) FontWeight.SemiBold else FontWeight.Normal,
            color = if (emphasized) FcColors.Ink else FcColors.Silver,
        )
    }
}
