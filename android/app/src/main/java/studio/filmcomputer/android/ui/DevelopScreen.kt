package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Compare
import androidx.compose.material.icons.filled.Crop
import androidx.compose.material.icons.filled.Filter
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material.icons.filled.OutlinedFlag
import androidx.compose.material.icons.filled.ViewColumn
import androidx.compose.material.icons.filled.ZoomIn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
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
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.LensFilter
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
    val edit = vm.editFor(frame)
    val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
    val posInScope = scopeIds.indexOf(frameId).coerceAtLeast(0)

    var sheet by remember { mutableStateOf(ActiveSheet.NONE) }
    var filterDataFocus by remember { mutableStateOf(LensFilter.WARM_LIGHT) }
    var showFilmstrip by remember { mutableStateOf(false) }
    var showSplitDetail by remember { mutableStateOf(false) }
    var compareMode by remember { mutableStateOf(0) } // 0 = off, 1 = neutral wipe, 2 = lab-off wipe
    var wipeFraction by remember { mutableFloatStateOf(0.5f) }
    var scale by remember(frameId) { mutableFloatStateOf(1f) }
    var offset by remember(frameId) { mutableStateOf(Offset.Zero) }
    var inspectPoint by remember(frameId) { mutableStateOf(Offset(0.5f, 0.5f)) }
    var showNumericDialog by remember { mutableStateOf(false) }

    val picked = frame.id in vm.index.picks
    val availableControls = stock.controls
    if (vm.activeAxis !in availableControls) vm.activeAxis = Control.EXPOSURE
    val axis = vm.activeAxis
    val currentVal = edit.offset(axis)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        // Top darkroom bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(FcColors.Stage)
                .padding(horizontal = 4.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = { vm.route = Route.Library }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Library", tint = FcColors.Ink)
            }
            Column(
                modifier = Modifier
                    .weight(1f)
                    .clickable { showFilmstrip = !showFilmstrip },
            ) {
                Text(
                    edit.stockName(catalog),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = FcColors.Ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    buildString {
                        append("${posInScope + 1}/${scopeIds.size.coerceAtLeast(1)}")
                        edit.lens?.let { append(" · ${it.code}") }
                        if (stock.paper && edit.paper != null) {
                            append(" · ${if (edit.paper == "lab_scan_m") "Scan M" else "Crystal"}")
                        }
                        if (edit.oneLight) append(" · 1L")
                    },
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.SilverDim,
                )
            }
            IconButton(onClick = { vm.undo(frame) }, enabled = vm.canUndo(frame.id)) {
                Icon(Icons.AutoMirrored.Filled.Undo, "Undo", tint = if (vm.canUndo(frame.id)) FcColors.Ink else FcColors.SilverDim.copy(0.35f), modifier = Modifier.size(20.dp))
            }
            IconButton(onClick = { vm.redo(frame) }, enabled = vm.canRedo(frame.id)) {
                Icon(Icons.AutoMirrored.Filled.Redo, "Redo", tint = if (vm.canRedo(frame.id)) FcColors.Ink else FcColors.SilverDim.copy(0.35f), modifier = Modifier.size(20.dp))
            }
            IconButton(onClick = { vm.togglePick(frame.id) }) {
                Icon(
                    if (picked) Icons.Default.Flag else Icons.Default.OutlinedFlag,
                    "Pick",
                    tint = if (picked) FcColors.Marker else FcColors.Silver,
                    modifier = Modifier.size(20.dp),
                )
            }
            IconButton(onClick = { vm.openCamera(fromEdit = edit) }) {
                Icon(Icons.Default.CameraAlt, "Shoot this look", tint = FcColors.Marker, modifier = Modifier.size(20.dp))
            }
            IconButton(onClick = { sheet = ActiveSheet.EXPORT }) {
                Icon(Icons.Default.IosShare, "Export", tint = FcColors.Ink, modifier = Modifier.size(20.dp))
            }
        }

        // Main photograph stage
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .background(Color.Black)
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
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 3f
                            }
                        },
                        onTap = { pt ->
                            inspectPoint = Offset(
                                (pt.x / size.width.coerceAtLeast(1)).coerceIn(0.05f, 0.95f),
                                (pt.y / size.height.coerceAtLeast(1)).coerceIn(0.05f, 0.95f),
                            )
                        },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            val preview = vm.activePreview
            if (preview != null) {
                Image(
                    bitmap = preview.asImageBitmap(),
                    contentDescription = frame.name,
                    contentScale = ContentScale.Fit,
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
                        Image(
                            bitmap = cmp.asImageBitmap(),
                            contentDescription = "Compare",
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxSize(),
                        )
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
                        drawLine(FcColors.Marker, Offset(x, 0f), Offset(x, size.height), strokeWidth = 3f)
                    }
                    Text(
                        if (compareMode == 1) "Neutral | Print" else "Lab Tech Off | Print",
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = FcColors.Ink,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = 8.dp)
                            .background(Color.Black.copy(0.7f), RoundedCornerShape(4.dp))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }

                // Inspection brackets
                if (showSplitDetail || sheet == ActiveSheet.LAB_TECH) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val cx = size.width * inspectPoint.x
                        val cy = size.height * inspectPoint.y
                        val half = 28f
                        drawRect(
                            color = FcColors.Marker,
                            topLeft = Offset(cx - half, cy - half),
                            size = Size(half * 2, half * 2),
                            style = Stroke(width = 2f),
                        )
                    }
                }
            } else {
                CircularProgressIndicator(color = FcColors.Marker, strokeWidth = 2.dp)
            }

            if (vm.isRendering && preview != null) {
                CircularProgressIndicator(
                    color = FcColors.Marker,
                    strokeWidth = 2.dp,
                    modifier = Modifier.align(Alignment.TopEnd).padding(12.dp).size(18.dp),
                )
            }

            // Zoom badge & split toggle
            Row(
                modifier = Modifier.align(Alignment.BottomEnd).padding(10.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (scale > 1.05f) {
                    Text(
                        String.format("%.1f×", scale),
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = FcColors.Ink,
                        modifier = Modifier
                            .background(Color.Black.copy(0.7f), RoundedCornerShape(4.dp))
                            .clickable { scale = 1f; offset = Offset.Zero }
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                    )
                }
                Text(
                    if (scale > 1.05f) "Fit" else "1:1",
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
                    modifier = Modifier
                        .background(Color.Black.copy(0.7f), RoundedCornerShape(4.dp))
                        .clickable {
                            if (scale > 1.05f) { scale = 1f; offset = Offset.Zero } else { scale = 3f }
                        }
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }

        // Optional split detail loupe (hidden by default, matching Mac/iPad)
        if (showSplitDetail && vm.activePreview != null) {
            val bmp = vm.activePreview!!
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(110.dp)
                    .background(FcColors.Surround)
                    .border(0.5.dp, FcColors.Rule),
            ) {
                Box(modifier = Modifier.weight(1f).fillMaxHeight().clipToBounds()) {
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
                        color = FcColors.Marker,
                        modifier = Modifier.padding(6.dp).background(Color.Black.copy(0.6f)).padding(horizontal = 4.dp),
                    )
                }
            }
        }

        // Bottom control deck
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(FcColors.Stage)
                .padding(bottom = 4.dp),
        ) {
            HairlineDivider()

            if (showFilmstrip) {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.height(126.dp),
                ) {
                    items(scopeIds, key = { it }) { id ->
                        val f = vm.frameById(id) ?: return@items
                        LaunchedEffect(id) { vm.ensureThumb(f) }
                        val bmp = vm.thumbs[id]
                        Box(
                            modifier = Modifier
                                .size(width = 76.dp, height = 104.dp)
                                .background(FcColors.Panel)
                                .border(if (id == frameId) 2.dp else 0.5.dp, if (id == frameId) FcColors.Marker else FcColors.Rule)
                                .clickable { vm.openDevelop(id, scopeIds); showFilmstrip = false },
                        ) {
                            if (bmp != null) {
                                Image(bmp.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                            }
                        }
                    }
                }
            } else {
                // Control tabs (Exposure, Paper, Warmth, Tint)
                Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
                    availableControls.forEach { c ->
                        val v = edit.offset(c)
                        PanelOption(
                            title = c.displayName,
                            detail = if (abs(v) > 0.004) c.shortLabel(v, c.ev) else null,
                            selected = axis == c,
                            modifier = Modifier.weight(1f),
                        ) {
                            vm.activeAxis = c
                            vm.scheduleStripRender(frame, edit)
                        }
                    }
                }

                // Five linked sliding-window proof crops
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    val items = if (vm.stripBitmaps.size == 5) vm.stripBitmaps
                    else {
                        val center = axis.alignCenter(vm.stripCenters[axis], currentVal)
                        axis.stops(center, currentVal).map { it to null }
                    }
                    items.forEach { (stopVal, bmp) ->
                        val isCurrent = abs(stopVal - currentVal) < 0.005
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clickable {
                                    vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to stopVal)) }
                                },
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .aspectRatio(1.15f)
                                    .background(FcColors.Panel)
                                    .border(if (isCurrent) 2.dp else 0.5.dp, if (isCurrent) FcColors.Marker else FcColors.Rule),
                            ) {
                                if (bmp != null) {
                                    Image(bmp.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                }
                            }
                            Spacer(Modifier.height(2.dp))
                            Text(
                                axis.shortLabel(stopVal),
                                fontSize = 10.sp,
                                fontFamily = FontFamily.Monospace,
                                color = if (isCurrent) FcColors.Marker else FcColors.SilverDim,
                            )
                        }
                    }
                }

                // Fine ruler + chevrons + numeric entry
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        onClick = {
                            val next = axis.bounded(currentVal - axis.step, currentVal)
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to next)) }
                        },
                        modifier = Modifier.size(34.dp),
                    ) { Icon(Icons.Default.ChevronLeft, "Decrease", tint = FcColors.Silver) }

                    Slider(
                        value = currentVal.toFloat(),
                        onValueChange = { v ->
                            val rounded = axis.bounded(v.toDouble(), currentVal)
                            vm.updateEdit(frame, recordUndo = false) { it.copy(manual = it.manual + (axis to rounded)) }
                        },
                        valueRange = (-axis.limit).toFloat()..axis.limit.toFloat(),
                        colors = SliderDefaults.colors(
                            thumbColor = FcColors.Marker,
                            activeTrackColor = FcColors.Marker,
                            inactiveTrackColor = FcColors.Rule,
                        ),
                        modifier = Modifier.weight(1f),
                    )

                    IconButton(
                        onClick = {
                            val next = axis.bounded(currentVal + axis.step, currentVal)
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to next)) }
                        },
                        modifier = Modifier.size(34.dp),
                    ) { Icon(Icons.Default.ChevronRight, "Increase", tint = FcColors.Silver) }

                    Text(
                        axis.label(currentVal, unit = axis.ev),
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        color = FcColors.Marker,
                        modifier = Modifier
                            .clickable { showNumericDialog = true }
                            .padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
            }

            HairlineDivider()

            // Bottom tool strip (Film, Lab Tech, Compare, Strips, Detail, Crop)
            Row(
                modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp, horizontal = 4.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
            ) {
                ToolButton(Icons.Default.Filter, "Stock") { sheet = ActiveSheet.STOCK_FINISH }
                ToolButton(Icons.Default.AutoFixHigh, "Lab Tech", active = edit.assisted && stock.id != "neutral") { sheet = ActiveSheet.LAB_TECH }
                ToolButton(Icons.Default.Compare, "Compare", active = compareMode != 0) {
                    compareMode = (compareMode + 1) % 3
                    if (compareMode != 0) vm.renderCompareTarget(frame, edit, neutral = compareMode == 1)
                }
                ToolButton(Icons.Default.ViewColumn, "Strips") { sheet = ActiveSheet.TEST_STRIPS }
                ToolButton(Icons.Default.ZoomIn, "Detail", active = showSplitDetail) { showSplitDetail = !showSplitDetail }
                ToolButton(Icons.Default.Crop, "Crop", active = edit.crop != null) { sheet = ActiveSheet.CROP }
            }
        }
    }

    if (showNumericDialog) {
        var text by remember { mutableStateOf(String.format("%.2f", currentVal)) }
        AlertDialog(
            onDismissRequest = { showNumericDialog = false },
            containerColor = FcColors.Panel,
            title = { Text(axis.displayName) },
            text = {
                OutlinedTextField(
                    value = text,
                    onValueChange = { text = it },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                    singleLine = true,
                    suffix = { if (axis.ev) Text("EV") },
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    text.toDoubleOrNull()?.let { v ->
                        val b = axis.bounded(v, currentVal)
                        vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to b)) }
                    }
                    showNumericDialog = false
                }) { Text("Apply", color = FcColors.Marker) }
            },
            dismissButton = {
                TextButton(onClick = {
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
private fun ToolButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    active: Boolean = false,
    onClick: () -> Unit,
) {
    Column(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, label, tint = if (active) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(20.dp))
        Spacer(Modifier.height(2.dp))
        Text(label, fontSize = 10.sp, color = if (active) FcColors.Marker else FcColors.SilverDim)
    }
}
