package studio.filmcomputer.android.ui

import android.Manifest
import android.content.pm.PackageManager
import android.opengl.GLSurfaceView
import android.view.OrientationEventListener
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.GridOff
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.camera.CameraCapabilityScanner
import studio.filmcomputer.android.camera.CameraLensInfo
import studio.filmcomputer.android.camera.SpectralCameraController
import studio.filmcomputer.android.camera.SpectralGlRenderer
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.CaptureCombo
import studio.filmcomputer.android.core.DngSaveDestination
import studio.filmcomputer.android.core.LensFilter
import java.util.Locale
import kotlin.math.roundToInt

@Composable
fun CameraScreen(vm: AppViewModel) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val catalog = vm.catalog ?: return

    var hasPermission by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        hasPermission = granted
    }
    LaunchedEffect(Unit) {
        if (!hasPermission) permissionLauncher.launch(Manifest.permission.CAMERA)
    }

    val lenses = remember(hasPermission) {
        if (hasPermission) CameraCapabilityScanner.scanBackLenses(context) else emptyList()
    }
    var selectedLensIdx by remember(lenses) {
        val main = lenses.indexOfFirst { it.zoomLabel == "1×" }.coerceAtLeast(0)
        mutableIntStateOf(main)
    }
    val activeLens: CameraLensInfo? = lenses.getOrNull(selectedLensIdx)
    var selectedRawOpt by remember(activeLens?.openCameraId, activeLens?.physicalCameraId) {
        mutableStateOf(activeLens?.defaultRaw)
    }

    var surfaceReady by remember { mutableStateOf(false) }
    var isResumed by remember { mutableStateOf(true) }
    var evSlider by remember { mutableFloatStateOf(0f) }
    var isCapturing by remember { mutableStateOf(false) }
    var flashAlphaTarget by remember { mutableFloatStateOf(0f) }
    val flashAlpha by animateFloatAsState(flashAlphaTarget, tween(120), label = "flash")
    var focusPoint by remember { mutableStateOf<Offset?>(null) }
    var showFilterTray by remember { mutableStateOf(false) }
    var showFinishSheet by remember { mutableStateOf(false) }
    var showFilterData by remember { mutableStateOf<LensFilter?>(null) }
    var showSensorDialog by remember { mutableStateOf(false) }
    var glViewRef by remember { mutableStateOf<GLSurfaceView?>(null) }

    LaunchedEffect(flashAlphaTarget) {
        if (flashAlphaTarget > 0f) {
            delay(90)
            flashAlphaTarget = 0f
        }
    }
    LaunchedEffect(focusPoint) {
        if (focusPoint != null) {
            delay(900)
            focusPoint = null
        }
    }

    val controller = remember {
        SpectralCameraController(
            context = context,
            onStatus = { msg -> vm.showMessage(msg) },
            onCaptureStarted = {
                isCapturing = true
                flashAlphaTarget = 0.7f
            },
            onRawCaptured = { file, isLandscape ->
                vm.onCameraRawCaptured(
                    tempDng = file,
                    shotEdit = vm.cameraEdit,
                    shotAspect = vm.cameraAspect,
                    shotCombo = vm.cameraCombo,
                    dngDest = vm.cameraDngDestination,
                    saveSidecar = vm.cameraSaveSidecar,
                    rollId = vm.cameraActiveRollId,
                    isLandscapeCapture = isLandscape,
                )
            },
            onCaptureFinished = { isCapturing = false },
        )
    }

    val renderer = remember {
        SpectralGlRenderer(
            onSurfaceTextureReady = { st ->
                controller.setSurfaceTexture(st)
                surfaceReady = true
            },
            onRequestRender = { glViewRef?.requestRender() },
        )
    }

    // Lifecycle observer: cleanly close Camera2 on ON_PAUSE (prevents ERROR_CAMERA_DISABLED = 3)
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_PAUSE -> {
                    isResumed = false
                    glViewRef?.onPause()
                    controller.pause()
                }
                Lifecycle.Event.ON_RESUME -> {
                    isResumed = true
                    glViewRef?.onResume()
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }

    // Keep live GLSL spectral LUTs + optical grain/halation synced
    LaunchedEffect(vm.cameraShaderLuts) {
        renderer.setLuts(vm.cameraShaderLuts)
    }
    LaunchedEffect(vm.cameraLiveFx, vm.cameraEdit.finish) {
        renderer.setLiveEffects(vm.cameraLiveFx, vm.cameraEdit.finish)
    }

    // Single unified camera open trigger (eliminates startup double-open race!)
    LaunchedEffect(surfaceReady, isResumed, activeLens, selectedRawOpt, hasPermission) {
        if (surfaceReady && isResumed && hasPermission && activeLens != null) {
            renderer.setPreviewGeometry(activeLens.previewSize.width, activeLens.previewSize.height, activeLens.sensorOrientation)
            controller.resume(activeLens, selectedRawOpt)
        }
    }

    // Hardware volume button shutter trigger
    LaunchedEffect(vm.shutterTrigger) {
        if (vm.shutterTrigger > 0 && hasPermission && isResumed && !isCapturing) {
            controller.capture()
        }
    }

    // Track physical orientation for DNG EXIF tag and clean up on exit
    DisposableEffect(Unit) {
        val orientListener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == ORIENTATION_UNKNOWN) return
                val snapped = ((orientation + 45) / 90 * 90) % 360
                controller.setDeviceRotation(snapped)
            }
        }
        orientListener.enable()
        onDispose {
            orientListener.disable()
            controller.stopThread()
            renderer.release()
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        if (!hasPermission) {
            Column(
                modifier = Modifier.fillMaxSize().padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Text("Camera permission required", fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                Spacer(Modifier.height(8.dp))
                Text("Film Computer uses Camera2 RAW capture to shoot in native spectral film simulation.", color = FcColors.Silver, fontSize = 14.sp)
                Spacer(Modifier.height(20.dp))
                Button(
                    onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) },
                    colors = ButtonDefaults.buttonColors(containerColor = FcColors.Marker, contentColor = Color.Black),
                ) { Text("Allow camera", fontWeight = FontWeight.SemiBold) }
                Spacer(Modifier.height(8.dp))
                TextButton(onClick = { vm.route = Route.Library }) { Text("Back to Library", color = FcColors.Silver) }
            }
            return
        }

        Column(modifier = Modifier.fillMaxSize()) {
            // Top bar: Exit, Combo, MP, Aspect, FX (grain+halation), Grid, Info
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color.Black.copy(alpha = 0.85f))
                    .padding(horizontal = 4.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                IconButton(onClick = { vm.route = Route.Library }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.Close, "Exit camera", tint = FcColors.Ink)
                }

                // Format combo pill: RAW+HEIC / RAW+JPG / RAW
                CamPill(vm.cameraCombo.shortLabel, highlight = false) {
                    val entries = CaptureCombo.entries
                    val next = entries[(entries.indexOf(vm.cameraCombo) + 1) % entries.size]
                    vm.setCameraComboMode(next)
                }

                // Megapixel RAW pill
                val mpLabel = selectedRawOpt?.label ?: "NO RAW"
                CamPill(mpLabel, highlight = selectedRawOpt?.isMaxResolutionMode == true) {
                    val opts = activeLens?.rawSizes ?: emptyList()
                    if (opts.size > 1) {
                        val idx = opts.indexOf(selectedRawOpt).coerceAtLeast(0)
                        selectedRawOpt = opts[(idx + 1) % opts.size]
                    } else {
                        showSensorDialog = true
                    }
                }

                // Live GPU Grain + Halation FX toggle pill
                CamPill(if (vm.cameraLiveFx) "G+H" else "BASE", highlight = vm.cameraLiveFx) {
                    vm.setCameraLiveFxEnabled(!vm.cameraLiveFx)
                }

                // Aspect ratio pill
                CamPill(vm.cameraAspect.label, highlight = vm.cameraAspect == CameraAspect.XPAN_65_24) {
                    val entries = CameraAspect.entries
                    val next = entries[(entries.indexOf(vm.cameraAspect) + 1) % entries.size]
                    vm.setCameraAspectPreset(next)
                }

                Row {
                    IconButton(onClick = { vm.setCameraGrid(!vm.cameraShowGrid) }, modifier = Modifier.size(32.dp)) {
                        Icon(
                            if (vm.cameraShowGrid) Icons.Default.GridOn else Icons.Default.GridOff,
                            "Grid",
                            tint = if (vm.cameraShowGrid) FcColors.Ink else FcColors.SilverDim,
                            modifier = Modifier.size(17.dp),
                        )
                    }
                    IconButton(onClick = { showSensorDialog = true }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Default.Info, "Camera & DNG settings", tint = FcColors.Silver, modifier = Modifier.size(17.dp))
                    }
                }
            }

            // Live Spectral Viewfinder + framing mask + quick filter tray
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .background(Color.Black)
                    .pointerInput(Unit) {
                        detectTapGestures { pt ->
                            val nx = (pt.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            val ny = (pt.y / size.height.coerceAtLeast(1)).coerceIn(0f, 1f)
                            focusPoint = pt
                            controller.tapToFocus(nx, ny)
                        }
                    },
            ) {
                AndroidView(
                    factory = { ctx ->
                        GLSurfaceView(ctx).apply {
                            setEGLContextClientVersion(3)
                            setRenderer(renderer)
                            renderMode = GLSurfaceView.RENDERMODE_WHEN_DIRTY
                            glViewRef = this
                        }
                    },
                    modifier = Modifier.fillMaxSize(),
                )

                val aspect = vm.cameraAspect
                val preview = activeLens?.previewSize
                val isRotated = ((activeLens?.sensorOrientation ?: 90) % 180) != 0
                val srcAspect = if (preview != null) {
                    if (isRotated) preview.height.toFloat() / preview.width.toFloat()
                    else preview.width.toFloat() / preview.height.toFloat()
                } else 3f / 4f

                Canvas(modifier = Modifier.fillMaxSize()) {
                    val dstAspect = size.width / size.height.coerceAtLeast(1f)
                    val dispW: Float
                    val dispH: Float
                    if (srcAspect > dstAspect) {
                        dispW = size.width
                        dispH = size.width / srcAspect
                    } else {
                        dispH = size.height
                        dispW = size.height * srcAspect
                    }
                    val ox = (size.width - dispW) / 2f
                    val oy = (size.height - dispH) / 2f

                    val targetRatio = if (aspect == CameraAspect.XPAN_65_24) aspect.ratio.toFloat()
                    else if (dispW < dispH) (1.0 / aspect.ratio).toFloat()
                    else aspect.ratio.toFloat()

                    val frameW: Float
                    val frameH: Float
                    if (targetRatio > srcAspect) {
                        frameW = dispW
                        frameH = dispW / targetRatio
                    } else {
                        frameH = dispH
                        frameW = dispH * targetRatio
                    }
                    val fx = ox + (dispW - frameW) / 2f
                    val fy = oy + (dispH - frameH) / 2f

                    val mask = Path().apply {
                        fillType = PathFillType.EvenOdd
                        addRect(Rect(0f, 0f, size.width, size.height))
                        addRect(Rect(fx, fy, fx + frameW, fy + frameH))
                    }
                    drawPath(mask, Color.Black.copy(alpha = 0.72f))
                    drawRect(Color.White.copy(alpha = 0.55f), Offset(fx, fy), Size(frameW, frameH), style = Stroke(1.5f))

                    if (vm.cameraShowGrid) {
                        for (i in 1..2) {
                            val gx = fx + frameW * (i / 3f)
                            val gy = fy + frameH * (i / 3f)
                            drawLine(Color.White.copy(alpha = 0.22f), Offset(gx, fy), Offset(gx, fy + frameH), 1f)
                            drawLine(Color.White.copy(alpha = 0.22f), Offset(fx, gy), Offset(fx + frameW, gy), 1f)
                        }
                    }

                    focusPoint?.let { fp ->
                        drawRect(
                            color = FcColors.Marker,
                            topLeft = Offset(fp.x - 36f, fp.y - 36f),
                            size = Size(72f, 72f),
                            style = Stroke(2.2f),
                        )
                    }
                }

                // Mounted filter / roll status badges at top-left
                Row(
                    modifier = Modifier.align(Alignment.TopStart).padding(10.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    vm.cameraEdit.lens?.let { lf ->
                        CamBadge("${lf.code} ${lf.compensation}", FcColors.Marker)
                    }
                    val roll = vm.cameraActiveRollId?.let { id -> vm.index.rolls.firstOrNull { it.id == id } }
                    if (roll != null) {
                        CamBadge(roll.name, FcColors.Silver)
                    }
                }

                // Inline one-tap spectral glass filter ring tray
                androidx.compose.animation.AnimatedVisibility(
                    visible = showFilterTray,
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(Color.Black.copy(alpha = 0.86f))
                            .border(0.5.dp, FcColors.Rule)
                            .padding(horizontal = 10.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        // Clear filter button
                        val noneSelected = vm.cameraEdit.lens == null
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier.clickable { vm.updateCameraEdit { it.withLens(null) } },
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(FcColors.PanelElevated)
                                    .border(if (noneSelected) 2.dp else 1.dp, if (noneSelected) FcColors.Marker else FcColors.Rule, CircleShape),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text("OFF", fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = if (noneSelected) FcColors.Marker else FcColors.Silver)
                            }
                            Spacer(Modifier.height(2.dp))
                            Text("Clear", fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                        }

                        LensFilter.entries.forEach { lf ->
                            val seated = vm.cameraEdit.lens == lf
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.clickable {
                                    vm.updateCameraEdit { it.withLens(if (seated) null else lf) }
                                },
                            ) {
                                FilterRingIcon(filter = lf, seated = seated, size = 38.dp)
                                Spacer(Modifier.height(2.dp))
                                Text(
                                    lf.code,
                                    fontSize = 9.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (seated) FcColors.Marker else FcColors.Silver,
                                )
                            }
                        }

                        IconButton(
                            onClick = { showFilterData = vm.cameraEdit.lens ?: LensFilter.WARM_LIGHT },
                            modifier = Modifier.size(32.dp),
                        ) {
                            Icon(Icons.Default.Description, "Filter spec sheet", tint = FcColors.Silver, modifier = Modifier.size(16.dp))
                        }
                    }
                }

                // Shutter flash
                if (flashAlpha > 0f) {
                    Box(modifier = Modifier.fillMaxSize().background(Color.White.copy(alpha = flashAlpha)))
                }
            }

            // Bottom camera controls deck
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(FcColors.Stage)
                    .padding(top = 8.dp, bottom = 14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // Quick aspect buttons (65:24 & 4:3) + Quick Filter button + Lens switcher (0.6x / 1x / 3x / 5x)
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                        listOf(CameraAspect.XPAN_65_24, CameraAspect.FOUR_THREE).forEach { a ->
                            val sel = vm.cameraAspect == a
                            Text(
                                a.label,
                                fontSize = 11.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal,
                                color = if (sel) Color.Black else FcColors.Silver,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .background(if (sel) FcColors.Marker else FcColors.PanelElevated)
                                    .clickable { vm.setCameraAspectPreset(a) }
                                    .padding(horizontal = 7.dp, vertical = 4.dp),
                            )
                        }

                        // Direct one-tap warming/cooling filter pill
                        val mounted = vm.cameraEdit.lens
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .background(if (showFilterTray || mounted != null) FcColors.PanelElevated else FcColors.Surround)
                                .border(0.75.dp, if (mounted != null || showFilterTray) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
                                .clickable { showFilterTray = !showFilterTray }
                                .padding(horizontal = 7.dp, vertical = 4.dp),
                        ) {
                            if (mounted != null) {
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .clip(CircleShape)
                                        .background(Color(0xFF000000.toInt() or mounted.rgbHex)),
                                )
                            }
                            Text(
                                mounted?.code ?: "FILTER",
                                fontSize = 11.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = if (mounted != null) FontWeight.Bold else FontWeight.Normal,
                                color = if (mounted != null || showFilterTray) FcColors.Marker else FcColors.Silver,
                            )
                        }
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        lenses.forEachIndexed { idx, lens ->
                            val sel = idx == selectedLensIdx
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(CircleShape)
                                    .background(if (sel) FcColors.PanelElevated else Color.Transparent)
                                    .border(1.dp, if (sel) FcColors.Marker else FcColors.Rule, CircleShape)
                                    .clickable { selectedLensIdx = idx },
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    lens.zoomLabel,
                                    fontSize = 10.sp,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = if (sel) FontWeight.Bold else FontWeight.Normal,
                                    color = if (sel) FcColors.Marker else FcColors.Silver,
                                )
                            }
                        }
                    }
                }

                // Live EV compensation slider
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        String.format(Locale.US, "%+.1f EV", evSlider),
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (kotlin.math.abs(evSlider) > 0.05f) FcColors.Marker else FcColors.SilverDim,
                        modifier = Modifier.width(56.dp).clickable {
                            evSlider = 0f
                            controller.setExposureCompensation(0)
                        },
                    )
                    Slider(
                        value = evSlider,
                        onValueChange = { v ->
                            evSlider = (v * 3f).roundToInt() / 3f
                            val step = activeLens?.aeCompStep?.toFloat()?.takeIf { it > 0f } ?: (1f / 6f)
                            controller.setExposureCompensation((evSlider / step).roundToInt())
                        },
                        valueRange = -2f..2f,
                        colors = SliderDefaults.colors(
                            thumbColor = FcColors.Marker,
                            activeTrackColor = FcColors.Marker,
                            inactiveTrackColor = FcColors.Rule,
                        ),
                        modifier = Modifier.weight(1f).height(24.dp),
                    )
                }

                // Live spectral film stock strip
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 14.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    itemsIndexed(catalog.stocks) { idx, stock ->
                        val sel = vm.cameraEdit.index == idx && vm.cameraEdit.virtual == null
                        Text(
                            stock.name,
                            fontSize = 12.sp,
                            fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (sel) FcColors.Ink else FcColors.SilverDim,
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .background(if (sel) FcColors.PanelElevated else Color.Transparent)
                                .border(if (sel) 1.dp else 0.5.dp, if (sel) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
                                .clickable {
                                    vm.updateCameraEdit {
                                        it.copy(
                                            index = idx,
                                            virtual = null,
                                            paper = if (stock.paper) it.paper else null,
                                            oneLight = if (stock.hasOneLightEnlarger) it.oneLight else false,
                                        )
                                    }
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }
                }

                // Shutter row: Last capture thumbnail | Shutter button | Finish & Filters
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 28.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .clip(RoundedCornerShape(6.dp))
                            .background(FcColors.Panel)
                            .border(1.dp, FcColors.Rule, RoundedCornerShape(6.dp))
                            .clickable {
                                val fid = vm.lastCapturedFrameId ?: vm.frames.firstOrNull()?.id
                                if (fid != null) vm.openDevelop(fid)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        vm.lastCapturedThumb?.let { bmp ->
                            Image(bmp.asImageBitmap(), "Last shot", contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                        }
                        if (vm.cameraDevelopingCount > 0) {
                            Box(
                                modifier = Modifier.fillMaxSize().background(Color.Black.copy(0.5f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = FcColors.Marker, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
                            }
                        }
                    }

                    Box(
                        modifier = Modifier
                            .size(72.dp)
                            .clip(CircleShape)
                            .border(3.dp, Color.White, CircleShape)
                            .padding(5.dp)
                            .clip(CircleShape)
                            .background(if (isCapturing) FcColors.Marker else Color.White)
                            .clickable(enabled = !isCapturing) { controller.capture() },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (isCapturing) {
                            CircularProgressIndicator(color = Color.Black, strokeWidth = 2.dp, modifier = Modifier.size(22.dp))
                        }
                    }

                    IconButton(
                        onClick = { showFinishSheet = true },
                        modifier = Modifier
                            .size(48.dp)
                            .clip(CircleShape)
                            .background(FcColors.Panel)
                            .border(1.dp, FcColors.Rule, CircleShape),
                    ) {
                        Icon(Icons.Default.Tune, "Film finish & filters", tint = FcColors.Ink)
                    }
                }
            }
        }
    }

    if (showFinishSheet) {
        StockAndFinishSheet(
            vm = vm,
            edit = vm.cameraEdit,
            frame = null,
            isRaw = true,
            onUpdateEdit = { fn -> vm.updateCameraEdit(fn) },
            onOpenStockLab = null,
            onOpenFilterData = { lf -> showFinishSheet = false; showFilterData = lf },
            onDismiss = { showFinishSheet = false },
        )
    }

    showFilterData?.let { lf ->
        FilterDataSheetModal(
            initialFilter = lf,
            mounted = vm.cameraEdit.lens,
            onMount = { m -> vm.updateCameraEdit { it.withLens(m) } },
            onDismiss = { showFilterData = null },
        )
    }

    if (showSensorDialog) {
        AlertDialog(
            onDismissRequest = { showSensorDialog = false },
            containerColor = FcColors.Panel,
            title = { Text("Camera & Backup Settings") },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    SectionCaption("DNG storage (Google Photos)")
                    DngSaveDestination.entries.forEach { dest ->
                        val sel = vm.cameraDngDestination == dest
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(4.dp))
                                .background(if (sel) FcColors.PanelElevated else FcColors.Surround)
                                .border(if (sel) 1.5.dp else 0.5.dp, if (sel) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
                                .clickable { vm.setCameraDngDest(dest) }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                        ) {
                            Text(dest.label, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) FcColors.Ink else FcColors.Silver)
                            Text(dest.detail, fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                        }
                    }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Live viewfinder grain & halation", fontSize = 13.sp, color = FcColors.Ink)
                        Switch(
                            checked = vm.cameraLiveFx,
                            onCheckedChange = { vm.setCameraLiveFxEnabled(it) },
                            colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = FcColors.Marker),
                        )
                    }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Save .film.json sidecar", fontSize = 13.sp, color = FcColors.Ink)
                        Switch(
                            checked = vm.cameraSaveSidecar,
                            onCheckedChange = { vm.setCameraSidecar(it) },
                            colors = SwitchDefaults.colors(checkedThumbColor = Color.Black, checkedTrackColor = FcColors.Marker),
                        )
                    }

                    HairlineDivider()
                    SectionCaption("Detected back lenses")
                    lenses.forEach { l ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(FcColors.Surround, RoundedCornerShape(4.dp))
                                .padding(8.dp),
                        ) {
                            Text(
                                "${l.zoomLabel} (${l.eq35Mm} mm eq · id ${l.physicalCameraId ?: l.openCameraId})",
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = FcColors.Ink,
                            )
                            if (l.rawSizes.isEmpty()) {
                                Text("RAW_SENSOR: not exposed", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                            } else {
                                l.rawSizes.forEach { opt ->
                                    Text(
                                        "  RAW ${opt.size.width}×${opt.size.height} (${opt.label})",
                                        fontSize = 11.sp,
                                        fontFamily = FontFamily.Monospace,
                                        color = FcColors.Silver,
                                    )
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showSensorDialog = false }) { Text("Done", color = FcColors.Marker) } },
        )
    }
}

@Composable
private fun CamPill(text: String, highlight: Boolean, onClick: () -> Unit) {
    Text(
        text = text,
        fontSize = 10.sp,
        fontFamily = FontFamily.Monospace,
        fontWeight = FontWeight.SemiBold,
        color = if (highlight) FcColors.Marker else FcColors.Ink,
        modifier = Modifier
            .clip(RoundedCornerShape(4.dp))
            .background(FcColors.PanelElevated)
            .border(0.5.dp, if (highlight) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 6.dp, vertical = 5.dp),
    )
}

@Composable
private fun CamBadge(text: String, color: Color) {
    Text(
        text = text,
        fontSize = 10.sp,
        fontFamily = FontFamily.Monospace,
        color = color,
        modifier = Modifier
            .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(3.dp))
            .padding(horizontal = 6.dp, vertical = 2.dp),
    )
}
