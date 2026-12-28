package studio.filmcomputer.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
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
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.OutlinedFlag
import androidx.compose.material.icons.filled.ViewColumn
import androidx.compose.material.icons.filled.ViewSidebar
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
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
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.LensFilter
import java.util.Locale
import kotlin.math.abs

enum class ActiveSheet {
    NONE, STOCK_FINISH, FILM_SETTINGS, STOCK_LAB, LAB_TECH, TEST_STRIPS, CROP, EXPORT, FILTER_DATA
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
    val diverged = roll != null &&
        (edit.individualStock || edit.virtual != null || edit.index != catalog.indexOfStock(roll.stockId))
    val validScopeIds = remember(scopeIds, frameId, vm.frames) {
        PhotoStageGeometry.resolveScope(frameId, scopeIds, vm.frames.map { it.id }.toSet())
    }
    val posInScope = validScopeIds.indexOf(frameId).coerceAtLeast(0)
    val pagerState = rememberPagerState(initialPage = posInScope) { validScopeIds.size.coerceAtLeast(1) }
    val coroutineScope = rememberCoroutineScope()
    val filmstripState = rememberLazyListState()

    var sheet by remember { mutableStateOf(ActiveSheet.NONE) }
    var filterDataFocus by remember { mutableStateOf(LensFilter.WARM_LIGHT) }
    var showFilmstrip by remember { mutableStateOf(false) }
    var showSplitDetail by remember { mutableStateOf(false) }
    var immersive by remember { mutableStateOf(false) }
    var compareMode by remember { mutableStateOf(0) } // 0 = off, 1 = neutral wipe, 2 = lab-off wipe
    var wipeFraction by remember { mutableFloatStateOf(0.5f) }
    var transform by remember { mutableStateOf(StageTransform()) }
    var isPinching by remember { mutableStateOf(false) }
    var inspectPoint by remember { mutableStateOf(Offset(0.5f, 0.5f)) }
    var showNumericDialog by remember { mutableStateOf(false) }
    var selectedStage by remember { mutableStateOf(EditingStage.DEVELOP) }
    var compareOutputs by remember(frameId) { mutableStateOf(false) }
    val stage = if (stock.paper || stock.slide) selectedStage else EditingStage.DEVELOP
    val availableControls = stock.axesFor(stage)
    // Keep the selected film and output controls independent of each other and of the recipe.
    val lastAxis = remember(frameId, stock.id) { mutableStateMapOf<EditingStage, Control>() }
    val axis = lastAxis[stage]?.takeIf { it in availableControls }
        ?: availableControls.firstOrNull() ?: Control.EXPOSURE
    var auditionVal by remember(frameId, axis) { mutableStateOf<Double?>(null) }

    LaunchedEffect(frameId, stage, stock.id, axis) {
        selectedStage = stage
        vm.selectAxis(frame, edit, axis)
    }

    BackHandler(enabled = immersive) {
        immersive = false
    }

    DisposableEffect(Unit) {
        onDispose {
            if (vm.route !is Route.Develop) {
                vm.onDevelopClosed()
            }
        }
    }

    val latestFrameId by rememberUpdatedState(frameId)
    val latestScopeIds by rememberUpdatedState(validScopeIds)
    LaunchedEffect(pagerState) {
        snapshotFlow { pagerState.currentPage }
            .distinctUntilChanged()
            .collect { page ->
                val targetId = latestScopeIds.getOrNull(page) ?: return@collect
                if (targetId != latestFrameId) {
                    vm.openDevelop(targetId, latestScopeIds, renderDelayMs = 80L)
                }
            }
    }

    LaunchedEffect(frameId, validScopeIds) {
        transform = StageTransform()
        isPinching = false
        inspectPoint = Offset(0.5f, 0.5f)
        val targetPage = validScopeIds.indexOf(frameId)
        if (targetPage >= 0 && pagerState.currentPage != targetPage) {
            pagerState.scrollToPage(targetPage)
        }
    }

    LaunchedEffect(showFilmstrip, posInScope, validScopeIds.size) {
        if (showFilmstrip && validScopeIds.isNotEmpty()) {
            filmstripState.animateScrollToItem(posInScope.coerceIn(0, validScopeIds.lastIndex))
        }
    }

    val picked = frame.id in vm.index.picks
    val currentVal = edit.offset(axis)
    val displayVal = auditionVal ?: currentVal
    val center = axis.alignCenter(vm.stripCenters[axis], currentVal)
    val stops = axis.stops(center, currentVal)

    LaunchedEffect(frame.id, edit.crop) {
        transform = StageTransform()
    }

    LaunchedEffect(frame.id, compareMode, edit) {
        if (compareMode != 0) vm.renderCompareTarget(frame, edit, neutral = compareMode == 1)
        else vm.clearCompareBitmap()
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

    var scanning by remember(frameId) { mutableStateOf(false) }
    if (scanning) {
        ScanWorkspace(vm, frame, stock, edit, inspectPoint, compareOutputs) { apply, point ->
            if (apply != null) {
                inspectPoint = point
                vm.updateEdit(frame) { apply }
            }
            scanning = false
        }
        return
    }

    val tabs: @Composable () -> Unit = {
        EditorStages(stage, stock, edit) { next ->
            showFilmstrip = false
            if (next == EditingStage.FINISH) {
                compareOutputs = false
                scanning = true
            } else {
                selectedStage = next
            }
        }
    }

    val photograph: @Composable (Modifier) -> Unit = { stage ->
        // Light Table photograph stage with horizontal photo swiping
        val canSwipe = PhotoStageGeometry.canSwipePages(
            pageCount = validScopeIds.size,
            scale = transform.scale,
            compareMode = compareMode,
            isPinching = isPinching,
        )
        Box(
            modifier = stage
                .background(if (immersive) Color.Black else FcColors.Surround)
                .clipToBounds(),
        ) {
            HorizontalPager(
                state = pagerState,
                userScrollEnabled = canSwipe,
                beyondViewportPageCount = 1,
                pageSpacing = if (immersive) 16.dp else 12.dp,
                key = { page -> validScopeIds.getOrElse(page) { page.toString() } },
                modifier = Modifier.fillMaxSize(),
            ) { page ->
                val pageFrameId = validScopeIds.getOrNull(page)
                val pageFrame = pageFrameId?.let { vm.frameById(it) }
                if (pageFrame != null) {
                    val isActivePage = pageFrame.id == frame.id
                    val pageEdit = vm.editFor(pageFrame)
                    LaunchedEffect(pageFrame.id) { vm.ensureThumb(pageFrame) }
                    val pageBitmap = vm.previews[pageFrame.id]
                        ?: (if (isActivePage) vm.activePreview else null)
                        ?: vm.thumbs[pageFrame.id]
                    val pageTransform = if (isActivePage) transform else StageTransform()
                    val latestBitmap by rememberUpdatedState(pageBitmap)

                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(
                                horizontal = if (immersive) 0.dp else 10.dp,
                                vertical = if (immersive) 0.dp else 8.dp,
                            )
                            .clipToBounds()
                            .pointerInput(pageFrame.id, isActivePage) {
                                if (!isActivePage) return@pointerInput
                                detectTapGestures(
                                    onDoubleTap = { pt ->
                                        if (compareMode != 0) return@detectTapGestures
                                        val bmp = latestBitmap
                                        transform = PhotoStageGeometry.toggleDoubleTap(
                                            current = transform,
                                            tapX = pt.x,
                                            tapY = pt.y,
                                            stageW = size.width.toFloat(),
                                            stageH = size.height.toFloat(),
                                            imageW = (bmp?.width ?: 0).toFloat(),
                                            imageH = (bmp?.height ?: 0).toFloat(),
                                        )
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
                            }
                            .pointerInput(pageFrame.id, isActivePage) {
                                if (!isActivePage) return@pointerInput
                                awaitEachGesture {
                                    awaitFirstDown(requireUnconsumed = false)
                                    var hadMultiTouch = false
                                    var isPanningZoomed = false
                                    var totalPan = Offset.Zero
                                    val touchSlop = viewConfiguration.touchSlop
                                    try {
                                        do {
                                            val event = awaitPointerEvent()
                                            if (compareMode != 0) continue
                                            val canceled = event.changes.any { it.isConsumed }
                                            val pressedCount = event.changes.count { it.pressed }
                                            if (!canceled) {
                                                val bmp = latestBitmap
                                                val imgW = (bmp?.width ?: 0).toFloat()
                                                val imgH = (bmp?.height ?: 0).toFloat()
                                                val stageW = size.width.toFloat()
                                                val stageH = size.height.toFloat()
                                                val panChange = event.calculatePan()
                                                if (pressedCount >= 2) {
                                                    if (!hadMultiTouch) {
                                                        hadMultiTouch = true
                                                        isPinching = true
                                                    }
                                                    val zoomChange = event.calculateZoom()
                                                    val centroid = event.calculateCentroid(useCurrent = false)
                                                    if (zoomChange != 1f || panChange != Offset.Zero) {
                                                        transform = PhotoStageGeometry.applyTransform(
                                                            current = transform,
                                                            zoomChange = zoomChange,
                                                            panX = panChange.x,
                                                            panY = panChange.y,
                                                            centroidX = centroid.x,
                                                            centroidY = centroid.y,
                                                            stageW = stageW,
                                                            stageH = stageH,
                                                            imageW = imgW,
                                                            imageH = imgH,
                                                        )
                                                    }
                                                    event.changes.forEach { it.consume() }
                                                } else if (hadMultiTouch) {
                                                    event.changes.forEach { it.consume() }
                                                } else if (transform.isZoomed && pressedCount == 1) {
                                                    totalPan += panChange
                                                    if (!isPanningZoomed && totalPan.getDistance() > touchSlop) {
                                                        isPanningZoomed = true
                                                    }
                                                    if (isPanningZoomed) {
                                                        transform = PhotoStageGeometry.applyPan(
                                                            current = transform,
                                                            panX = panChange.x,
                                                            panY = panChange.y,
                                                            stageW = stageW,
                                                            stageH = stageH,
                                                            imageW = imgW,
                                                            imageH = imgH,
                                                        )
                                                        event.changes.forEach { if (it.positionChanged()) it.consume() }
                                                    }
                                                }
                                            }
                                        } while (event.changes.any { it.pressed })
                                    } finally {
                                        if (hadMultiTouch) {
                                            isPinching = false
                                            if (!transform.isZoomed) {
                                                transform = StageTransform()
                                            }
                                        }
                                    }
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (pageBitmap != null) {
                            LensRevealImage(
                                bitmap = pageBitmap,
                                lens = pageEdit.lens,
                                frameKey = pageFrame.id,
                                contentDescription = pageFrame.name,
                                modifier = Modifier
                                    .fillMaxSize()
                                    .graphicsLayer {
                                        scaleX = pageTransform.scale
                                        scaleY = pageTransform.scale
                                        translationX = pageTransform.offsetX
                                        translationY = pageTransform.offsetY
                                    },
                            )

                            // Compare wipe overlay
                            if (isActivePage && compareMode != 0 && vm.compareBitmap != null) {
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
                            if (isActivePage && (showSplitDetail || sheet == ActiveSheet.LAB_TECH)) {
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
                    }
                }
            }

            if (vm.isRendering && vm.activePreview != null) {
                CircularProgressIndicator(
                    color = FcColors.Marker,
                    strokeWidth = 1.5.dp,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(horizontal = if (immersive) 8.dp else 18.dp, vertical = if (immersive) 8.dp else 16.dp)
                        .size(14.dp),
                )
            }

            // Minimal inspection readout (Fit / 1:1 / Split Detail)
            if (!immersive) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(horizontal = 14.dp, vertical = 12.dp)
                        .background(Color.Black.copy(0.68f))
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "Fit",
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (transform.scale <= 1.05f) FcColors.Ink else FcColors.SilverDim,
                        modifier = Modifier.clickable { transform = StageTransform() },
                    )
                    Text(
                        if (transform.scale > 1.05f) String.format(Locale.US, "%.1f×", transform.scale) else "1:1",
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (transform.scale > 1.05f) FcColors.Marker else FcColors.SilverDim,
                        modifier = Modifier.clickable {
                            if (transform.scale > 1.05f) {
                                transform = StageTransform()
                            } else {
                                compareMode = 0
                                transform = StageTransform(scale = PhotoStageGeometry.DOUBLE_TAP_ZOOM)
                            }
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
    }

    val controls: @Composable () -> Unit = {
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
                        state = filmstripState,
                        contentPadding = PaddingValues(vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.height(148.dp),
                    ) {
                        itemsIndexed(validScopeIds, key = { _, id -> id }) { idx, id ->
                            val f = vm.frameById(id) ?: return@itemsIndexed
                            LaunchedEffect(id) { vm.ensureThumb(f) }
                            val bmp = vm.thumbs[id]
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.clickable {
                                    showFilmstrip = false
                                    if (idx != pagerState.currentPage) {
                                        transform = StageTransform()
                                        coroutineScope.launch {
                                            if (abs(idx - pagerState.currentPage) == 1) {
                                                pagerState.animateScrollToPage(idx)
                                            } else {
                                                pagerState.scrollToPage(idx)
                                            }
                                        }
                                    }
                                },
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(width = 82.dp, height = 108.dp)
                                        .background(FcColors.Panel)
                                        .proofBorder(id == frameId),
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
                }
                if (!showFilmstrip && stage == EditingStage.OUTPUT) {
                    OutputPicker(stock, edit, update = { next -> vm.updateEdit(frame) { next } }) {
                        compareOutputs = true
                        scanning = true
                    }
                }
                if (!showFilmstrip && availableControls.isNotEmpty()) {
                    // 1. Control axis headers (tap active axis for numeric precision entry!)
                    Row(modifier = Modifier.fillMaxWidth()) {
                        availableControls.forEach { c ->
                            val active = axis == c
                            val valNum = if (active) displayVal else edit.offset(c)
                            val pinned = c in edit.pins
                            Column(
                                modifier = Modifier
                                    .weight(if (c.ev) 1.48f else 1f)
                                    .clickable {
                                        if (active) showNumericDialog = true
                                        else {
                                            auditionVal = null
                                            lastAxis[stage] = c
                                        }
                                    }
                                    .padding(vertical = 5.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text(
                                    stock.controlTitle(c, edit),
                                    fontSize = 12.sp, lineHeight = 14.sp,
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
                                        c.label(valNum, unit = active && c.ev),
                                        fontSize = 11.sp,
                                        fontFamily = FontFamily.Monospace,
                                        color = if (active) FcColors.Marker else FcColors.SilverDim,
                                    )
                                }
                            }
                        }
                        if (stage == EditingStage.DEVELOP && stock.paper) {
                            ScanTextButton("Film settings", modifier = Modifier.weight(1f).heightIn(min = 46.dp)) {
                                sheet = ActiveSheet.FILM_SETTINGS
                            }
                        }
                    }

                    // 2. Five linked proof crops with sweep-to-audition gesture (matching Scale.swift)
                    val tiles = if (axis == vm.activeAxis && vm.stripBitmaps.map { it.first } == stops)
                        vm.stripBitmaps else stops.map { it to null }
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
                                    .proofBorder(isCurrent)
                                    .clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to stopVal)) }
                                    },
                            ) {
                                bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                            }
                        }
                    }

                    // 3. Continuous scrollable Vernier tape ruler (Option A)
                    DarkroomRuler(
                        axis = axis,
                        title = stock.controlTitle(axis, edit),
                        stops = stops,
                        value = displayVal,
                        onPreview = { v ->
                            auditionVal = v
                            vm.scheduleDevelopRender(frame, edit.copy(manual = edit.manual + (axis to v)), delayMs = 16L)
                        },
                        onCommit = { v ->
                            auditionVal = null
                            if (v < stops.first() - 1e-8 || v > stops.last() + 1e-8) {
                                vm.stripCenters[axis] = axis.center(v)
                            }
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to v)) }
                        },
                        onStep = { dir ->
                            val next = axis.bounded(currentVal + dir * axis.step, currentVal)
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to next)) }
                        },
                    )

                    // 4. Slim read-only full-range position indicator
                    DarkroomRangeTrack(
                        axis = axis,
                        stops = stops,
                        value = displayVal,
                    )
                }

                Spacer(Modifier.height(4.dp))
                HairlineDivider()

                // 5. Film stock and Lab Tech readout
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(64.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Left: Stock badge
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
                                .width(3.dp)
                                .height(40.dp)
                                .background(if (diverged) FcColors.Marker else Color.White.copy(alpha = 0.55f), CircleShape),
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
                                color = if (diverged) FcColors.Marker else FcColors.SilverDim,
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
                            Text("Lab Tech", fontSize = 13.sp, lineHeight = 17.sp, maxLines = 1, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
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
                        if (availableControls.isEmpty()) {
                            Text("Film balance and locks", fontSize = 11.sp, color = FcColors.Silver)
                        } else {
                            val labDelta = edit.contribution(axis, vm.activeDecision)
                            val total = displayVal + labDelta
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                DeckFigure("Manual", axis.label(displayVal), false)
                                DeckFigure("Lab", axis.label(labDelta), false)
                                DeckFigure("Total", axis.label(total), true)
                            }
                        }
                    }
                }
            }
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
            val compact = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp < 398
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
                    text = String.format(Locale.US, "%02d / %02d", posInScope + 1, validScopeIds.size.coerceAtLeast(1)),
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
                    if (compareMode != 0) transform = StageTransform()
                }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.Compare, "Compare", tint = if (compareMode != 0) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(18.dp))
                }
                if (compact) {
                    var expanded by remember { mutableStateOf(false) }
                    Box {
                        IconButton({ expanded = true }, Modifier.size(34.dp)) {
                            Icon(Icons.Default.MoreHoriz, "More tools", tint = FcColors.Silver)
                        }
                        DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                            DropdownMenuItem(text = { Text("Test strips") }, onClick = {
                                expanded = false
                                sheet = ActiveSheet.TEST_STRIPS
                            })
                            DropdownMenuItem(text = { Text("Crop") }, onClick = {
                                expanded = false
                                sheet = ActiveSheet.CROP
                            })
                            DropdownMenuItem(text = { Text(if (picked) "Remove pick" else "Pick") }, onClick = {
                                expanded = false
                                vm.togglePick(frame.id)
                            })
                            DropdownMenuItem(text = { Text("Shoot this stock") }, onClick = {
                                expanded = false
                                vm.openCamera(fromEdit = edit)
                            })
                        }
                    }
                } else {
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
                }
                IconButton(onClick = { sheet = ActiveSheet.EXPORT }, modifier = Modifier.size(36.dp)) {
                    Icon(Icons.Default.IosShare, "Export", tint = FcColors.Ink, modifier = Modifier.size(19.dp))
                }
            }
            HairlineDivider()
        }

        // Keep the photograph and stage tabs reachable on a rotated phone.
        BoxWithConstraints(Modifier.fillMaxSize()) {
            if (immersive) {
                photograph(Modifier.fillMaxSize())
            } else if (maxWidth > maxHeight && maxWidth >= 500.dp) {
                val side = (maxWidth * .4f).coerceIn(308.dp, 424.dp)
                Row(Modifier.fillMaxSize()) {
                    photograph(Modifier.weight(1f).fillMaxHeight())
                    Column(Modifier.width(side).fillMaxHeight()) {
                        tabs()
                        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.Center) { controls() }
                    }
                }
            } else {
                val limit = maxHeight * .63f
                Column(Modifier.fillMaxSize()) {
                    tabs()
                    photograph(Modifier.weight(1f).fillMaxWidth())
                    Column(Modifier.heightIn(max = limit).verticalScroll(rememberScrollState())) { controls() }
                }
            }
        }
    }

    if (showNumericDialog) {
        var text by remember { mutableStateOf(String.format(Locale.US, "%.2f", currentVal)) }
        AlertDialog(
            onDismissRequest = { showNumericDialog = false },
            containerColor = FcColors.Panel,
            title = { Text(stock.controlTitle(axis, edit)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    stock.controlHelp(axis, edit)?.let { Text(it, color = FcColors.Silver) }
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
        ActiveSheet.STOCK_FINISH, ActiveSheet.FILM_SETTINGS -> StockAndFinishSheet(
            showSettings = sheet == ActiveSheet.FILM_SETTINGS,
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
            onDismiss = { sheet = ActiveSheet.FILM_SETTINGS },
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
        Text(label, fontSize = 9.sp, lineHeight = 12.sp, maxLines = 1, color = FcColors.SilverDim)
        Text(
            value,
            lineHeight = 14.sp, maxLines = 1,
            fontSize = 11.sp,
            fontFamily = FontFamily.Monospace,
            fontWeight = if (emphasized) FontWeight.SemiBold else FontWeight.Normal,
            color = if (emphasized) FcColors.Ink else FcColors.Silver,
        )
    }
}
