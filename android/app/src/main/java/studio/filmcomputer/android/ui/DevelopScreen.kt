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
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.OutlinedFlag
import androidx.compose.material.icons.filled.ViewColumn
import androidx.compose.material.icons.automirrored.filled.ViewSidebar
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.core.BWPaperTone
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.PrintPaper
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

enum class ActiveSheet {
    NONE, STOCK_FINISH, FILM_SETTINGS, STOCK_LAB, LAB_TECH, TEST_STRIPS, CROP, EXPORT, FILTER_DATA
}

@Composable
fun DevelopScreen(vm: AppViewModel, frameId: String, scopeIds: List<String>) {
    val palette = LocalOpticalPalette.current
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
    var filterDataFocus by remember { mutableStateOf(LensFilter.WARM) }
    var filterDataShowBayonet by remember { mutableStateOf(true) }
    var showFilmstrip by remember { mutableStateOf(false) }
    var showExposureStrip by remember { mutableStateOf(true) }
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
    val stage = if (stock.paper || stock.slide || stock.isBW) selectedStage else EditingStage.DEVELOP
    val lastAxis = remember(frameId, stock.id) { mutableStateMapOf<EditingStage, Control>() }
    val calibrating = stock.slide && stage == EditingStage.DEVELOP && lastAxis[stage] in calibrationAxes
    val availableControls = stock.axesFor(stage, calibrating)
    val axis = lastAxis[stage]?.takeIf { it in availableControls }
        ?: availableControls.firstOrNull() ?: Control.EXPOSURE
    var auditionVal by remember(frameId, axis) { mutableStateOf<Double?>(null) }
    var colorHeadPreview by remember(frameId) { mutableStateOf<Pair<Double, Double>?>(null) }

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
                append("sRGB · LINEAR")
            } else if (stock.id == "natural") {
                append("NATURAL · 2D CHROMA")
            } else {
                append(stock.family.uppercase())
                append(" · ${edit.finish.gateMm.toInt()}MM")
                if (edit.virtual == null && stock.underReview) append(" · REVIEW")
            }
            edit.lens?.let { append(" · ${it.code}") }
            if (edit.oneLight) append(" · 1L")
            stock.outputBadge(edit.paper, catalog)?.let { append(" · ${it.uppercase()}") }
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

    BackHandler(enabled = calibrating && !immersive && sheet == ActiveSheet.NONE && !showFilmstrip) {
        lastAxis[stage] = Control.EXPOSURE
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

    val photograph: @Composable (Modifier) -> Unit = { stageModifier ->
        val canSwipe = PhotoStageGeometry.canSwipePages(
            pageCount = validScopeIds.size,
            scale = transform.scale,
            compareMode = compareMode,
            isPinching = isPinching,
        )
        Box(
            modifier = stageModifier
                .background(if (immersive) Color.Black else palette.well)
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
                                start = if (immersive) 0.dp else 14.dp,
                                end = if (immersive) 0.dp else 14.dp,
                                top = if (immersive) 0.dp else 12.dp,
                                bottom = if (immersive) 0.dp else 54.dp,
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
                                    drawLine(Color(0xFFF3F2EE), Offset(x, 0f), Offset(x, size.height), strokeWidth = 1.6.dp.toPx())
                                    drawCircle(palette.wellSignal, radius = 6.dp.toPx(), center = Offset(x, size.height * 0.5f))
                                }
                                Text(
                                    if (compareMode == 1) "NEUTRAL  |  PRINT" else "LAB OFF  |  PRINT",
                                    fontSize = 9.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 0.9.sp,
                                    color = Color(0xFFF3F2EE),
                                    modifier = Modifier
                                        .align(Alignment.TopCenter)
                                        .padding(top = 6.dp)
                                        .clip(CircleShape)
                                        .background(palette.glass)
                                        .border(1.dp, palette.glassLine, CircleShape)
                                        .padding(horizontal = 10.dp, vertical = 4.dp),
                                )
                            }

                            // Precision inspection brackets (detail loupe / Lab Tech spot-meter)
                            if (isActivePage && (showSplitDetail || sheet == ActiveSheet.LAB_TECH)) {
                                Canvas(modifier = Modifier.fillMaxSize()) {
                                    val cx = size.width * inspectPoint.x
                                    val cy = size.height * inspectPoint.y
                                    val half = 24.dp.toPx()
                                    val arm = 8.dp.toPx()
                                    val stroke = 1.6.dp.toPx()
                                    val mark = palette.wellSignal
                                    drawLine(mark, Offset(cx - half, cy - half), Offset(cx - half + arm, cy - half), stroke)
                                    drawLine(mark, Offset(cx - half, cy - half), Offset(cx - half, cy - half + arm), stroke)
                                    drawLine(mark, Offset(cx + half, cy - half), Offset(cx + half - arm, cy - half), stroke)
                                    drawLine(mark, Offset(cx + half, cy - half), Offset(cx + half, cy - half + arm), stroke)
                                    drawLine(mark, Offset(cx - half, cy + half), Offset(cx - half + arm, cy + half), stroke)
                                    drawLine(mark, Offset(cx - half, cy + half), Offset(cx - half, cy + half - arm), stroke)
                                    drawLine(mark, Offset(cx + half, cy + half), Offset(cx + half - arm, cy + half), stroke)
                                    drawLine(mark, Offset(cx + half, cy + half), Offset(cx + half, cy + half - arm), stroke)
                                }
                            }
                        } else {
                            CircularProgressIndicator(color = palette.wellSignal, strokeWidth = 1.5.dp, modifier = Modifier.size(22.dp))
                        }
                    }
                }
            }

            // Corner optical fiducials inside the calibrated photo well
            if (!immersive) {
                OpticalFiducialsOverlay(
                    modifier = Modifier.padding(start = 6.dp, end = 6.dp, top = 6.dp, bottom = 46.dp),
                )
            }

            // Active mounted Wratten glass badge (top-left of photo well)
            if (!immersive && edit.lens != null) {
                val lf = edit.lens!!
                Row(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(horizontal = 14.dp, vertical = 12.dp)
                        .clip(CircleShape)
                        .background(palette.glass)
                        .border(1.dp, palette.glassLine, CircleShape)
                        .clickable {
                            filterDataFocus = lf
                            filterDataShowBayonet = true
                            sheet = ActiveSheet.FILTER_DATA
                        }
                        .padding(horizontal = 9.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(Modifier.size(6.dp).clip(CircleShape).background(palette.wellSignal))
                    Text(
                        text = "${lf.code} · ${lf.mired.uppercase()} · ${lf.compensation.uppercase()}",
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 0.8.sp,
                        color = Color(0xFFF3F2EE),
                    )
                }
            }

            if (vm.isRendering && vm.activePreview != null) {
                CircularProgressIndicator(
                    color = palette.wellSignal,
                    strokeWidth = 1.5.dp,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(horizontal = if (immersive) 8.dp else 16.dp, vertical = if (immersive) 8.dp else 14.dp)
                        .size(14.dp),
                )
            }

            // Floating smoked-glass inspection dock (FIT · 1:1 · STRIP · ROLL · SPLIT · CROP)
            if (!immersive) {
                OpticalFloatingDock(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 10.dp),
                ) {
                    OpticalDockButton(
                        label = "Fit",
                        active = transform.scale <= 1.05f && !showFilmstrip && compareMode == 0,
                    ) {
                        transform = StageTransform()
                        compareMode = 0
                    }
                    OpticalDockButton(
                        label = if (transform.scale > 1.05f) String.format(Locale.US, "%.1f×", transform.scale) else "1:1",
                        active = transform.scale > 1.05f,
                    ) {
                        if (transform.scale > 1.05f) {
                            transform = StageTransform()
                        } else {
                            compareMode = 0
                            transform = StageTransform(scale = PhotoStageGeometry.DOUBLE_TAP_ZOOM)
                        }
                    }
                    OpticalDockDivider()
                    OpticalDockButton(
                        label = "Strip",
                        active = showExposureStrip && !showFilmstrip,
                    ) {
                        showFilmstrip = false
                        showExposureStrip = !showExposureStrip
                    }
                    OpticalDockButton(
                        label = "Roll",
                        active = showFilmstrip,
                    ) {
                        showFilmstrip = !showFilmstrip
                    }
                    OpticalDockDivider()
                    OpticalDockButton(
                        label = "Split",
                        active = compareMode != 0,
                    ) {
                        compareMode = (compareMode + 1) % 3
                        if (compareMode != 0) transform = StageTransform()
                    }
                    if (stage == EditingStage.OUTPUT && stock.paper) {
                        OpticalDockButton(
                            label = "5×",
                            active = false,
                        ) {
                            compareOutputs = true
                            scanning = true
                        }
                    } else {
                        OpticalDockButton(
                            label = "Crop",
                            active = edit.crop != null,
                        ) {
                            sheet = ActiveSheet.CROP
                        }
                    }
                }
            }
        }
    }

    // Compact stock + Lab Tech readout (kept for short-landscape splitDeck fallback)
    val compactReadout: @Composable () -> Unit = {
        HairlineDivider()
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(palette.rail)
                .height(62.dp)
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val selector = Modifier.weight(1.08f).fillMaxHeight()
            if (stage == EditingStage.OUTPUT && stock.paper) {
                OutputPicker(
                    stock, edit, edit.stockName(catalog), selector,
                    update = { next -> vm.updateEdit(frame) { next } },
                ) {
                    compareOutputs = true
                    scanning = true
                }
            } else {
                DeckSelector(edit.stockName(catalog), stockSpec, diverged, selector) {
                    sheet = ActiveSheet.STOCK_FINISH
                }
            }
            Box(modifier = Modifier.width(1.dp).height(38.dp).background(palette.line))
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .clickable { sheet = ActiveSheet.LAB_TECH }
                    .padding(start = 10.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Lab Tech", fontSize = 12.5.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                    OpticalMeterSwitch(
                        checked = edit.assisted && !stock.isDigital,
                        onCheckedChange = { on -> vm.updateEdit(frame) { it.copy(assisted = on, frozen = null) } },
                    )
                }
            }
        }
    }

    val controls: @Composable (Boolean, Boolean) -> Unit = { showFullRail, isWideRail ->
        // Optional split detail loupe
        if (!immersive && showSplitDetail && vm.activePreview != null) {
            val bmp = vm.activePreview!!
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(92.dp)
                    .padding(horizontal = 12.dp, vertical = 4.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .border(1.dp, palette.lineStrong, RoundedCornerShape(6.dp))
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
                    color = palette.wellSignal,
                    modifier = Modifier
                        .padding(6.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Color(0xB809090B))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }

        if (!immersive) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail),
            ) {
                // Perforated 35mm Roll Filmstrip Tray (toggled by ROLL dock button or 04 / 06 counter!)
                if (showFilmstrip) {
                    PerforatedRollFilmstrip(
                        frameIds = validScopeIds,
                        activeFrameId = frameId,
                        vm = vm,
                        listState = filmstripState,
                        onPickFrame = { idx ->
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
                    )
                    HairlineDivider()
                }

                // Slide Output Mode: Lightbox vs Lab Scan dual proofs
                if (!showFilmstrip && stage == EditingStage.OUTPUT && stock.slide) {
                    Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp)) {
                        OpticalSectionHeader("01", "Slide viewing", "D50 ARCHIVAL")
                        Spacer(Modifier.height(6.dp))
                        key(frame.id) {
                            val decision = edit.frozen ?: vm.activeDecision
                            SlideProofs(
                                edit, decision, inspectPoint, Modifier.height(152.dp),
                                render = { proof -> vm.engine.renderThumbnail(frame, proof, decision, maxEdge = 920) },
                                update = { next -> vm.updateEdit(frame) { next } },
                            )
                        }
                    }
                    HairlineDivider()
                }

                // CELL 1: Monumental Hero Readout + Live OpticalReticle (H&D / E-6 / Color Head)
                if (!showFilmstrip && availableControls.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        val rangeText = String.format(
                            Locale.US,
                            "−%.1f … +%.1f%s",
                            axis.limit,
                            axis.limit,
                            if (axis.ev) " EV" else "",
                        )
                        OpticalSectionHeader(
                            index = "01",
                            title = stock.controlTitle(axis, edit),
                            trailing = rangeText,
                        )

                        // Hero readout + Circular OpticalReticle
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                val heroFormatted = remember(displayVal) {
                                    val v = if (abs(displayVal) < 0.005) 0.0 else displayVal
                                    val sign = if (v > 0.0) "+" else if (v < 0.0) "−" else "+"
                                    "$sign${String.format(Locale.US, "%.2f", abs(v))}"
                                }
                                Row(
                                    verticalAlignment = Alignment.Bottom,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable { showNumericDialog = true }
                                        .padding(end = 6.dp),
                                ) {
                                    Text(
                                        text = heroFormatted,
                                        fontSize = if (isWideRail) 44.sp else 38.sp,
                                        fontWeight = FontWeight.Light,
                                        letterSpacing = (-1.6).sp,
                                        lineHeight = if (isWideRail) 44.sp else 38.sp,
                                        color = palette.ink,
                                        maxLines = 1,
                                    )
                                    Text(
                                        text = if (axis.ev) "EV" else axis.displayName.uppercase(),
                                        fontSize = 10.sp,
                                        fontFamily = FontFamily.Monospace,
                                        letterSpacing = 1.0.sp,
                                        color = palette.ink2,
                                        modifier = Modifier.padding(bottom = 5.dp),
                                    )
                                }

                                // Axis selector row (preserves exact Develop / Output / Slide Calibration semantics!)
                                DevelopmentAxes(
                                    stock, edit, stage, axis, displayVal,
                                    choose = {
                                        auditionVal = null
                                        lastAxis[stage] = it
                                    },
                                    precise = { showNumericDialog = true },
                                    openOutput = { selectedStage = EditingStage.OUTPUT },
                                )
                            }

                            Spacer(Modifier.width(10.dp))

                            // Live OpticalReticle: H&D / E-6 Reversal in Develop, interactive 2D Color Head in Output!
                            val reticleMode = if (stage == EditingStage.OUTPUT && stock.paper) {
                                val liveW = colorHeadPreview?.first ?: edit.offset(Control.WARMTH)
                                val liveT = colorHeadPreview?.second ?: edit.offset(Control.TINT)
                                ReticleMode.ColorHead(
                                    warmth = liveW,
                                    tint = liveT,
                                    maxWarmth = Control.WARMTH.limit,
                                    maxTint = Control.TINT.limit,
                                    onPreview = { w, t ->
                                        colorHeadPreview = w to t
                                        vm.previewDevelop(
                                            frame,
                                            edit.copy(manual = edit.manual + (Control.WARMTH to w) + (Control.TINT to t)),
                                        )
                                    },
                                    onCommit = { w, t ->
                                        colorHeadPreview = null
                                        vm.updateEdit(frame) {
                                            it.copy(manual = it.manual + (Control.WARMTH to w) + (Control.TINT to t))
                                        }
                                    },
                                )
                            } else {
                                ReticleMode.Sensitometer(
                                    value = displayVal,
                                    minVal = -axis.limit,
                                    maxVal = axis.limit,
                                    isSlide = stock.slide,
                                    profile = stock.baseline,
                                )
                            }
                            OpticalReticle(
                                mode = reticleMode,
                                size = if (isWideRail) 122.dp else 98.dp,
                            )
                        }

                        // Output paper quick segmented switcher when on Output stage
                        if (stage == EditingStage.OUTPUT && stock.paper) {
                            val activePaper = PrintPaper.fromCode(edit.scanOutputId(stock)) ?: PrintPaper.ENDURA
                            OpticalSegmentedBar(
                                labels = PrintPaper.entries.map { it.badge },
                                selectedIndex = PrintPaper.entries.indexOf(activePaper).coerceAtLeast(0),
                                onSelect = { idx ->
                                    val nextPaper = PrintPaper.entries[idx]
                                    vm.updateEdit(frame) { it.selectOutput(stock, nextPaper) }
                                },
                            )
                        }

                        // B&W Multigrade / Physical Split-Grade + D50 Baryta Fiber Tone inline Output block
                        if (stage == EditingStage.OUTPUT && stock.isBW) {
                            val splitActive = edit.isBWSplitGrade(stock)
                            val effGrade = edit.effectiveBWGrade()
                            val effTone = edit.bwTone ?: BWPaperTone.NEUTRAL_FB
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(palette.surface)
                                    .border(1.dp, palette.line, RoundedCornerShape(8.dp))
                                    .padding(10.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                OpticalSectionHeader(
                                    index = "B&W",
                                    title = "Baryta fiber & multigrade",
                                    trailing = if (splitActive) {
                                        String.format(Locale.US, "G0 %+.1f / G5 %+.1f", edit.bwSplitSoft ?: 0.0, edit.bwSplitHard ?: 0.0)
                                    } else {
                                        String.format(Locale.US, "GRADE %.1f · %s", effGrade, effTone.shortTitle.uppercase())
                                    },
                                    trailingAccent = splitActive || abs(effGrade - 2.0) > 0.05 || effTone != BWPaperTone.NEUTRAL_FB,
                                )
                                OpticalSegmentedBar(
                                    labels = BWPaperTone.entries.map { it.shortTitle },
                                    selectedIndex = BWPaperTone.entries.indexOf(effTone).coerceAtLeast(0),
                                    onSelect = { idx ->
                                        val next = BWPaperTone.entries[idx]
                                        vm.updateEdit(frame) { it.copy(bwTone = if (next == BWPaperTone.NEUTRAL_FB) null else next) }
                                    },
                                )
                                OpticalSegmentedBar(
                                    labels = listOf("Multigrade G0–G5", "Split-Grade G0+G5"),
                                    selectedIndex = if (splitActive) 1 else 0,
                                    onSelect = { idx ->
                                        vm.updateEdit(frame) {
                                            if (idx == 0) it.copy(bwSplitSoft = null, bwSplitHard = null)
                                            else it.copy(bwSplitSoft = it.bwSplitSoft ?: 0.0, bwSplitHard = it.bwSplitHard ?: 0.0)
                                        }
                                    },
                                )
                                if (!splitActive) {
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Text("CONTRAST GRADE", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                        Text(
                                            String.format(Locale.US, "G%.2f", effGrade),
                                            fontSize = 10.sp,
                                            fontFamily = FontFamily.Monospace,
                                            color = if (abs(effGrade - 2.0) > 0.05) palette.signal else palette.ink,
                                            modifier = Modifier.clickable { vm.updateEdit(frame) { it.copy(bwGrade = null) } },
                                        )
                                    }
                                    OpticalCaliperSlider(
                                        value = effGrade.toFloat(),
                                        minVal = 0f,
                                        maxVal = 5f,
                                        defaultVal = 2f,
                                        focused = true,
                                        step = 0.25f,
                                        onChange = { v ->
                                            val snapped = (v * 4).roundToInt() / 4.0
                                            vm.updateEdit(frame) { it.copy(bwGrade = if (abs(snapped - 2.0) < 0.01) null else snapped) }
                                        },
                                    )
                                } else {
                                    val softVal = edit.bwSplitSoft ?: 0.0
                                    val hardVal = edit.bwSplitHard ?: 0.0
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Text("SOFT G0 (HIGHLIGHTS)", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                        Text(
                                            String.format(Locale.US, "%+.2f EV", softVal),
                                            fontSize = 10.sp,
                                            fontFamily = FontFamily.Monospace,
                                            color = if (abs(softVal) > 0.02) palette.signal else palette.ink,
                                            modifier = Modifier.clickable { vm.updateEdit(frame) { it.copy(bwSplitSoft = 0.0) } },
                                        )
                                    }
                                    OpticalCaliperSlider(
                                        value = softVal.toFloat(),
                                        minVal = -2f,
                                        maxVal = 2f,
                                        defaultVal = 0f,
                                        focused = true,
                                        step = 0.1f,
                                        onChange = { v -> vm.updateEdit(frame) { it.copy(bwSplitSoft = (v * 10).roundToInt() / 10.0) } },
                                    )
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                        Text("HARD G5 (SHADOWS)", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                        Text(
                                            String.format(Locale.US, "%+.2f EV", hardVal),
                                            fontSize = 10.sp,
                                            fontFamily = FontFamily.Monospace,
                                            color = if (abs(hardVal) > 0.02) palette.signal else palette.ink,
                                            modifier = Modifier.clickable { vm.updateEdit(frame) { it.copy(bwSplitHard = 0.0) } },
                                        )
                                    }
                                    OpticalCaliperSlider(
                                        value = hardVal.toFloat(),
                                        minVal = -2f,
                                        maxVal = 2f,
                                        defaultVal = 0f,
                                        focused = false,
                                        step = 0.1f,
                                        onChange = { v -> vm.updateEdit(frame) { it.copy(bwSplitHard = (v * 10).roundToInt() / 10.0) } },
                                    )
                                }
                            }
                        }

                        // 5-frame Linked-Crop Exposure Strip (toggled by STRIP in dock)
                        if (showExposureStrip) {
                            val tiles = if (axis == vm.activeAxis && vm.stripBitmaps.map { it.first } == stops) {
                                vm.stripBitmaps
                            } else {
                                stops.map { it to null }
                            }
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
                                                    vm.previewDevelop(frame, edit.copy(manual = edit.manual + (axis to candidate)))
                                                }
                                            },
                                            onDragEnd = {
                                                val commit = swept
                                                auditionVal = null
                                                if (commit != null) {
                                                    vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to commit)) }
                                                }
                                            },
                                            onDragCancel = {
                                                auditionVal = null
                                                vm.scheduleDevelopRender(frame, edit)
                                            },
                                        )
                                    },
                                horizontalArrangement = Arrangement.spacedBy(ProofSpacing),
                            ) {
                                tiles.forEach { (stopVal, bmp) ->
                                    val isCurrent = abs(stopVal - displayVal) < 0.005
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .aspectRatio(ProofAspect)
                                            .clip(RoundedCornerShape(3.dp))
                                            .background(palette.well)
                                            .proofBorder(isCurrent)
                                            .clickable {
                                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                                vm.updateEdit(frame) { it.copy(manual = it.manual + (axis to stopVal)) }
                                            },
                                    ) {
                                        bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                                        Row(
                                            modifier = Modifier
                                                .align(Alignment.BottomStart)
                                                .padding(3.dp)
                                                .clip(RoundedCornerShape(2.dp))
                                                .background(Color(0xC709090B))
                                                .padding(horizontal = 4.dp, vertical = 1.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                                        ) {
                                            if (isCurrent) {
                                                Box(Modifier.size(4.dp).clip(CircleShape).background(palette.wellSignal))
                                            }
                                            Text(
                                                axis.shortLabel(stopVal, unit = false),
                                                fontSize = 8.sp,
                                                fontFamily = FontFamily.Monospace,
                                                color = Color(0xFFF3F2EE),
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        // Continuous scrollable etched Vernier tape + range overview rail
                        DarkroomRuler(
                            axis = axis,
                            title = stock.controlTitle(axis, edit),
                            stops = stops,
                            value = displayVal,
                            onPreview = { v ->
                                auditionVal = v
                                vm.previewDevelop(frame, edit.copy(manual = edit.manual + (axis to v)))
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

                        DarkroomRangeTrack(
                            axis = axis,
                            stops = stops,
                            value = displayVal,
                        )
                    }
                    HairlineDivider()
                }

                // CELL 2 & 3: EMULSION & OPTICS + SPECTRAL SENSITIVITY + INLINE FILTER BAY + LAB TECH LEDGER
                if (showFullRail) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        OpticalSectionHeader(
                            index = "02",
                            title = "Emulsion & optics",
                            trailing = if (stock.axes != null) "STOCK LAB ↗" else "STOCKS ↗",
                            onTrailingClick = {
                                sheet = if (stock.axes != null) ActiveSheet.STOCK_LAB else ActiveSheet.STOCK_FINISH
                            },
                        )

                        // Archival 35mm Rebate Badge + Stock / Output Selector + Film Gate pills
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            ArchivalRebateBadge(
                                stock = stock,
                                modifier = Modifier.clickable { sheet = ActiveSheet.STOCK_FINISH },
                            )
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(7.dp),
                            ) {
                                if (stage == EditingStage.OUTPUT && stock.paper) {
                                    OutputPicker(
                                        stock = stock,
                                        edit = edit,
                                        stockName = edit.stockName(catalog),
                                        modifier = Modifier.fillMaxWidth().height(42.dp),
                                        update = { next -> vm.updateEdit(frame) { next } },
                                        compare = {
                                            compareOutputs = true
                                            scanning = true
                                        },
                                    )
                                } else {
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable { sheet = ActiveSheet.STOCK_FINISH },
                                    ) {
                                        Text(
                                            text = edit.stockName(catalog),
                                            fontSize = 17.sp,
                                            fontWeight = FontWeight.Medium,
                                            letterSpacing = (-0.35).sp,
                                            color = palette.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = stockSpec,
                                            fontSize = 8.5.sp,
                                            fontFamily = FontFamily.Monospace,
                                            letterSpacing = 0.7.sp,
                                            color = if (diverged) palette.signal else palette.ink2,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }

                                // 16mm / 36mm / 56mm / 90mm / 200mm film gate quick pills
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    listOf(16, 36, 56, 90, 200).forEach { mm ->
                                        val active = abs(edit.finish.gateMm - mm) < 0.5
                                        OpticalPill(
                                            text = if (mm == 200) "8×10" else "${mm}mm",
                                            active = active,
                                            onClick = {
                                                vm.updateEdit(frame) { it.copy(finish = it.finish.copy(gateMm = mm.toDouble())) }
                                            },
                                            modifier = Modifier.weight(1f),
                                        )
                                    }
                                }
                            }
                        }

                        // 81λ Spectral Sensitivity Datasheet Card with live Wratten curve overlay
                        SpectralSensitivityCard(
                            stock = stock,
                            mountedFilter = if (stock.isBW) null else edit.lens,
                            mountedBWFilter = if (stock.isBW) edit.bwFilter else null,
                        )

                        // Inline physical machined optical filter bay (Color Bayonet vs B&W Wratten Contrast Glass)
                        if (!stock.isDigital) {
                            if (stock.isBW) {
                                BWWrattenBayInline(
                                    mounted = edit.bwFilter,
                                    onSelect = { flt -> vm.updateEdit(frame) { it.copy(bwFilter = flt) } },
                                )
                            } else {
                                OpticalFilterBayInline(
                                    mounted = edit.lens,
                                    onSelect = { lf -> vm.updateEdit(frame) { it.withLens(lf) } },
                                    onOpenBayonetLab = {
                                        filterDataFocus = edit.lens ?: LensFilter.WARM
                                        filterDataShowBayonet = true
                                        sheet = ActiveSheet.FILTER_DATA
                                    },
                                )
                            }

                            // Compact Grain / Halation / Diffusion hairline bars -> tap opens Film Settings
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { sheet = ActiveSheet.FILM_SETTINGS }
                                    .padding(top = 2.dp),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                FinishMeterBar("GRAIN", edit.finish.grain, Modifier.weight(1f))
                                FinishMeterBar("HALATION", edit.finish.halation, Modifier.weight(1f))
                                FinishMeterBar("DIFFUSION", edit.finish.diffusion, Modifier.weight(1f))
                            }
                        }
                    }

                    HairlineDivider()

                    // CELL 4: Monochrome Lab Tech + MANUAL / LAB / TOTAL Stop Ledger + Export CTA
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(9.dp),
                            ) {
                                OpticalMeterSwitch(
                                    checked = edit.assisted && !stock.isDigital,
                                    enabled = !stock.isDigital,
                                    onCheckedChange = { on -> vm.updateEdit(frame) { it.copy(assisted = on, frozen = null) } },
                                )
                                Text(
                                    "Lab Tech",
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = palette.ink,
                                    modifier = Modifier.clickable { sheet = ActiveSheet.LAB_TECH },
                                )
                            }
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.clickable { sheet = ActiveSheet.LAB_TECH },
                            ) {
                                OpticalPill(
                                    text = edit.intent.title,
                                    active = false,
                                    onClick = { sheet = ActiveSheet.LAB_TECH },
                                )
                                Text(
                                    text = if (edit.assisted && !stock.isDigital) "ACTIVE" else "OFF",
                                    fontSize = 9.sp,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 1.0.sp,
                                    color = palette.ink2,
                                )
                            }
                        }

                        if (availableControls.isNotEmpty()) {
                            val labDelta = edit.contribution(axis, vm.activeDecision)
                            val total = displayVal + labDelta
                            OpticalLedger(
                                entries = listOf(
                                    OpticalLedgerEntry("Manual", axis.label(displayVal)),
                                    OpticalLedgerEntry("Lab", axis.label(labDelta)),
                                    OpticalLedgerEntry("Total", axis.label(total, unit = axis.ev), emphasized = true),
                                ),
                                modifier = Modifier.clickable { sheet = ActiveSheet.LAB_TECH },
                            )
                        }

                        Button(
                            onClick = { sheet = ActiveSheet.EXPORT },
                            colors = ButtonDefaults.buttonColors(
                                containerColor = palette.invBg,
                                contentColor = palette.invInk,
                            ),
                            shape = RoundedCornerShape(7.dp),
                            modifier = Modifier.fillMaxWidth().height(40.dp),
                        ) {
                            Text(
                                "Export + Recipe  ↗",
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                letterSpacing = 0.2.sp,
                            )
                        }
                    }
                }
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (immersive) Color.Black else palette.bg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        // Unified Swiss architectural top bar
        if (!immersive) {
            val compact = LocalConfiguration.current.screenWidthDp < 410
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(50.dp)
                    .background(palette.rail)
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { vm.route = Route.Library }, modifier = Modifier.size(38.dp)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Library", tint = palette.ink2, modifier = Modifier.size(19.dp))
                }

                // Frame counter pill -> toggles 35mm Roll Filmstrip tray!
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(if (showFilmstrip) palette.invBg else palette.elev)
                        .border(1.dp, if (showFilmstrip) palette.invBg else palette.line, RoundedCornerShape(6.dp))
                        .clickable { showFilmstrip = !showFilmstrip }
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                ) {
                    Text(
                        text = String.format(Locale.US, "%02d / %02d", posInScope + 1, validScopeIds.size.coerceAtLeast(1)),
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Medium,
                        letterSpacing = 0.6.sp,
                        color = if (showFilmstrip) palette.invInk else palette.ink,
                    )
                }

                Spacer(Modifier.weight(1f))

                IconButton(onClick = { vm.undo(frame) }, enabled = vm.canUndo(frame.id), modifier = Modifier.size(32.dp)) {
                    Icon(
                        Icons.AutoMirrored.Filled.Undo,
                        "Undo",
                        tint = if (vm.canUndo(frame.id)) palette.ink2 else palette.ink3.copy(alpha = 0.30f),
                        modifier = Modifier.size(17.dp),
                    )
                }
                IconButton(onClick = { vm.redo(frame) }, enabled = vm.canRedo(frame.id), modifier = Modifier.size(32.dp)) {
                    Icon(
                        Icons.AutoMirrored.Filled.Redo,
                        "Redo",
                        tint = if (vm.canRedo(frame.id)) palette.ink2 else palette.ink3.copy(alpha = 0.30f),
                        modifier = Modifier.size(17.dp),
                    )
                }

                OpticalModeToggleButton(compact = true)

                if (compact) {
                    var expanded by remember { mutableStateOf(false) }
                    Box {
                        IconButton({ expanded = true }, Modifier.size(34.dp)) {
                            Icon(Icons.Default.MoreHoriz, "More tools", tint = palette.ink2, modifier = Modifier.size(18.dp))
                        }
                        DropdownMenu(expanded, onDismissRequest = { expanded = false }, containerColor = palette.rail) {
                            DropdownMenuItem(text = { Text("Detail loupe", color = palette.ink) }, onClick = {
                                expanded = false
                                showSplitDetail = !showSplitDetail
                            })
                            DropdownMenuItem(text = { Text("Bayonet filter lab", color = palette.ink) }, onClick = {
                                expanded = false
                                filterDataFocus = edit.lens ?: LensFilter.WARM
                                filterDataShowBayonet = true
                                sheet = ActiveSheet.FILTER_DATA
                            })
                            DropdownMenuItem(text = { Text("Test strips", color = palette.ink) }, onClick = {
                                expanded = false
                                sheet = ActiveSheet.TEST_STRIPS
                            })
                            DropdownMenuItem(text = { Text(if (picked) "Remove pick" else "Flag as pick", color = palette.ink) }, onClick = {
                                expanded = false
                                vm.togglePick(frame.id)
                            })
                            DropdownMenuItem(text = { Text("Shoot this stock", color = palette.signal) }, onClick = {
                                expanded = false
                                vm.openCamera(fromEdit = edit)
                            })
                        }
                    }
                } else {
                    IconButton(onClick = { showSplitDetail = !showSplitDetail }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.AutoMirrored.Filled.ViewSidebar, "Detail loupe", tint = if (showSplitDetail) palette.signal else palette.ink2, modifier = Modifier.size(17.dp))
                    }
                    IconButton(onClick = { sheet = ActiveSheet.TEST_STRIPS }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Default.ViewColumn, "Test strips", tint = palette.ink2, modifier = Modifier.size(17.dp))
                    }
                    IconButton(onClick = { vm.togglePick(frame.id) }, modifier = Modifier.size(32.dp)) {
                        Icon(if (picked) Icons.Default.Flag else Icons.Default.OutlinedFlag, "Pick", tint = if (picked) palette.signal else palette.ink2, modifier = Modifier.size(17.dp))
                    }
                    IconButton(onClick = { vm.openCamera(fromEdit = edit) }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Default.CameraAlt, "Shoot this stock", tint = palette.signal, modifier = Modifier.size(17.dp))
                    }
                }
                IconButton(onClick = { sheet = ActiveSheet.EXPORT }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.IosShare, "Export", tint = palette.ink, modifier = Modifier.size(18.dp))
                }
            }
            HairlineDivider()
        }

        // Responsive Optical Instrument Split (Portrait Phone vs Landscape/Tablet Workstation)
        BoxWithConstraints(Modifier.fillMaxSize()) {
            if (immersive) {
                photograph(Modifier.fillMaxSize())
            } else if (maxWidth > maxHeight && maxWidth >= 500.dp) {
                val splitDeck = maxHeight < 300.dp && maxWidth >= 560.dp
                val side = (maxWidth * 0.40f).coerceIn(if (splitDeck) 290.dp else 330.dp, 428.dp)
                Row(Modifier.fillMaxSize()) {
                    if (splitDeck) {
                        Column(Modifier.weight(1f).fillMaxHeight()) {
                            photograph(Modifier.weight(1f).fillMaxWidth())
                            compactReadout()
                        }
                    } else {
                        photograph(Modifier.weight(1f).fillMaxHeight())
                    }
                    VerticalDivider(thickness = 1.dp, color = palette.line)
                    Column(Modifier.width(side).fillMaxHeight().background(palette.rail)) {
                        tabs()
                        Column(
                            Modifier
                                .weight(1f)
                                .verticalScroll(rememberScrollState()),
                        ) {
                            controls(!splitDeck, true)
                        }
                    }
                }
            } else {
                val limit = maxHeight * 0.56f
                Column(Modifier.fillMaxSize()) {
                    tabs()
                    photograph(Modifier.weight(1f).fillMaxWidth())
                    HairlineDivider()
                    Column(
                        Modifier
                            .heightIn(max = limit)
                            .background(palette.rail)
                            .verticalScroll(rememberScrollState()),
                    ) {
                        controls(true, false)
                    }
                }
            }
        }
    }

    if (showNumericDialog) {
        val isRawExposure = axis == Control.EXPOSURE && frame.isRaw(catalog)
        var exifCompensation by remember(frame.id) { mutableStateOf<Double?>(null) }
        LaunchedEffect(frame.id, isRawExposure) {
            if (isRawExposure) {
                if (frame.cameraModel == null || frame.cameraEV == null) {
                    withContext(Dispatchers.IO) { vm.engine.ensureCameraProfile(frame) }
                }
                exifCompensation = vm.engine.readExposureCompensation(frame)
            }
        }
        val activeFrame = vm.frameById(frame.id) ?: frame
        val activeCamProfile = edit.cameraExposure(activeFrame, catalog)
        PreciseControlDialog(
            title = stock.controlTitle(axis, edit),
            help = stock.controlHelp(axis, edit),
            axis = axis,
            currentVal = currentVal,
            edit = edit,
            isRawExposure = isRawExposure,
            cameraEV = if (activeFrame.cameraEV != null) activeCamProfile.anchor else null,
            hasToneCurve = activeCamProfile.curve != null,
            exifCompensation = exifCompensation,
            onSelectRawMode = { mode -> vm.updateEdit(activeFrame) { it.selectRawExposure(mode) } },
            onToggleAutoExposure = { on -> vm.updateEdit(activeFrame) { it.withAutoExposure(on) } },
            onToggleRawBradford = { on -> vm.updateEdit(activeFrame) { it.copy(rawBradford = on) } },
            onChangeLensShading = { v -> vm.updateEdit(activeFrame) { it.copy(lensShading = v) } },
            onApplyValue = { v ->
                val b = axis.bounded(v, currentVal)
                vm.stripCenters[axis] = axis.center(b)
                vm.updateEdit(activeFrame) { it.copy(manual = it.manual + (axis to b)) }
            },
            onReset = {
                if (isRawExposure) {
                    vm.resetRawExposure(activeFrame)
                } else {
                    vm.stripCenters[axis] = 0.0
                    vm.updateEdit(activeFrame) { it.copy(manual = it.manual - axis) }
                }
            },
            onDismiss = { showNumericDialog = false },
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
            onOpenFilterData = { f ->
                filterDataFocus = f
                filterDataShowBayonet = false
                sheet = ActiveSheet.FILTER_DATA
            },
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.FILTER_DATA -> FilterDataSheetModal(
            initialFilter = filterDataFocus,
            mounted = edit.lens,
            stock = stock,
            proofBitmap = vm.activePreview,
            showBayonet = filterDataShowBayonet,
            onMount = { l -> vm.updateEdit(frame) { it.withLens(l) } },
            onDismiss = { sheet = ActiveSheet.NONE },
        )
        ActiveSheet.STOCK_LAB -> StockLabSheet(
            vm = vm,
            frame = frame,
            edit = edit,
            onApply = { virtual ->
                vm.updateEdit(frame) { it.copy(virtual = virtual, frozen = null) }
                sheet = ActiveSheet.NONE
            },
            onDismiss = { sheet = ActiveSheet.NONE },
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
private fun FinishMeterBar(label: String, value: Double, modifier: Modifier = Modifier) {
    val palette = LocalOpticalPalette.current
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(label, fontSize = 8.sp, fontFamily = FontFamily.Monospace, letterSpacing = 0.7.sp, color = palette.ink2)
            Text(
                String.format(Locale.US, "%.2f×", value),
                fontSize = 8.5.sp,
                fontFamily = FontFamily.Monospace,
                color = if (abs(value - 1.0) > 0.02) palette.signal else palette.ink,
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(2.dp)
                .background(palette.lineStrong),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth((value / 2.0).toFloat().coerceIn(0f, 1f))
                    .height(2.dp)
                    .background(if (abs(value - 1.0) > 0.02) palette.signal else palette.ink),
            )
        }
    }
}

/**
 * Perforated 35mm archival Roll Filmstrip tray with top & bottom film sprockets,
 * amber frame numbers (01A, 02A…), pick flags, and dual-edge ProofOutline.
 */
@Composable
private fun PerforatedRollFilmstrip(
    frameIds: List<String>,
    activeFrameId: String,
    vm: AppViewModel,
    listState: androidx.compose.foundation.lazy.LazyListState,
    onPickFrame: (Int) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color(0xFF0C0C0F))
            .padding(vertical = 7.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        FilmSprocketStrip()
        LazyRow(
            state = listState,
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            itemsIndexed(frameIds, key = { _, id -> id }) { idx, id ->
                val f = vm.frameById(id) ?: return@itemsIndexed
                LaunchedEffect(id) { vm.ensureThumb(f) }
                val bmp = vm.thumbs[id]
                val active = id == activeFrameId
                val picked = id in vm.index.picks

                Box(
                    modifier = Modifier
                        .size(width = 92.dp, height = 64.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(Color.Black)
                        .proofBorder(active)
                        .clickable { onPickFrame(idx) },
                ) {
                    bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                    Text(
                        text = String.format(Locale.US, "%02dA", idx + 1),
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Medium,
                        color = palette.wellSignal,
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .padding(3.dp)
                            .clip(RoundedCornerShape(2.dp))
                            .background(Color(0xB8000000))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                    if (picked) {
                        Icon(
                            Icons.Default.Flag,
                            contentDescription = "Pick",
                            tint = palette.wellSignal,
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .padding(3.dp)
                                .size(11.dp),
                        )
                    }
                }
            }
        }
        FilmSprocketStrip()
    }
}

@Composable
private fun FilmSprocketStrip() {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        repeat(18) {
            Box(
                modifier = Modifier
                    .size(width = 9.dp, height = 4.dp)
                    .clip(RoundedCornerShape(1.dp))
                    .background(Color(0x55F3F2EE)),
            )
        }
    }
}
