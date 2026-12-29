package studio.filmcomputer.android.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.opengl.GLSurfaceView
import android.view.OrientationEventListener
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.GridOff
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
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
import studio.filmcomputer.android.camera.ViewfinderGeometry
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.CaptureCombo
import studio.filmcomputer.android.core.DngSaveDestination
import studio.filmcomputer.android.core.FilmStoragePaths
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.PrintSaveDestination
import java.util.Locale
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

@Composable
fun CameraScreen(vm: AppViewModel) {
    // Camera viewfinder always stays in calibrated Darkroom mode so exposure & framing are never glazed by light chrome.
    CompositionLocalProvider(LocalOpticalPalette provides DarkroomPalette) {
        CameraScreenContent(vm)
    }
}

@Composable
private fun CameraScreenContent(vm: AppViewModel) {
    val palette = LocalOpticalPalette.current
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val haptic = LocalHapticFeedback.current
    val catalog = vm.catalog ?: return

    var hasPermission by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        hasPermission = granted
    }
    val backupFolderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) vm.linkBackupFolder(uri)
    }
    LaunchedEffect(Unit) {
        if (!hasPermission) permissionLauncher.launch(Manifest.permission.CAMERA)
    }

    val lenses = remember(hasPermission) {
        if (hasPermission) CameraCapabilityScanner.scanBackLenses(context) else emptyList()
    }
    var selectedLensIdx by remember(lenses) {
        val preferred = lenses.indexOfFirst { it.zoomLabel == vm.cameraLensZoom }
        val fallback = lenses.indexOfFirst { it.zoomLabel == "1×" }.coerceAtLeast(0)
        mutableIntStateOf(if (preferred >= 0) preferred else fallback)
    }
    val activeLens: CameraLensInfo? = lenses.getOrNull(selectedLensIdx)
    var selectedRawOpt by remember(activeLens?.openCameraId, activeLens?.physicalCameraId) {
        val pref = vm.cameraRawMpLabel?.let { lbl -> activeLens?.rawSizes?.firstOrNull { it.label == lbl } }
        mutableStateOf(pref ?: activeLens?.defaultRaw)
    }

    val view = LocalView.current
    var displayDegrees by remember(view) { mutableIntStateOf((view.display?.rotation ?: 0) * 90) }
    var deviceDegrees by remember { mutableStateOf<Int?>(null) }
    val geometry = remember(activeLens, displayDegrees) {
        ViewfinderGeometry(
            activeLens?.previewSize?.width ?: 1440,
            activeLens?.previewSize?.height ?: 1080,
            activeLens?.sensorOrientation ?: 90,
            displayDegrees,
        )
    }
    val captureRotation = geometry.captureRotation(deviceDegrees)
    val sideways = captureRotation % 180 != geometry.previewRotation % 180
    val crop = remember(geometry, vm.cameraAspect, captureRotation) {
        geometry.mask(vm.cameraAspect, captureRotation)
    }

    var surfaceReady by remember { mutableStateOf(false) }
    var isResumed by remember { mutableStateOf(true) }
    var evSlider by remember { mutableFloatStateOf(0f) }
    var isCapturing by remember { mutableStateOf(false) }
    var flashAlphaTarget by remember { mutableFloatStateOf(0f) }
    val flashAlpha by animateFloatAsState(flashAlphaTarget, tween(110), label = "flash")
    val shutterScale by animateFloatAsState(if (isCapturing) 0.90f else 1f, tween(90), label = "shutter")
    var focusPoint by remember(geometry) { mutableStateOf<Offset?>(null) }
    var tiltDegrees by remember { mutableFloatStateOf(0f) }
    var showFilterTray by remember { mutableStateOf(false) }
    var showFinishSheet by remember { mutableStateOf(false) }
    var showFilterData by remember { mutableStateOf<LensFilter?>(null) }
    var showSensorDialog by remember { mutableStateOf(false) }
    var glViewRef by remember { mutableStateOf<GLSurfaceView?>(null) }

    LaunchedEffect(flashAlphaTarget) {
        if (flashAlphaTarget > 0f) {
            delay(85)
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
                flashAlphaTarget = 0.65f
            },
            onCaptured = { file, isRaw ->
                vm.onCameraCaptured(
                    tempFile = file,
                    isRaw = isRaw,
                    shotEdit = vm.cameraEdit,
                    shotAspect = vm.cameraAspect,
                    shotCombo = vm.cameraCombo,
                    printDest = vm.cameraPrintDestination,
                    dngDest = vm.cameraDngDestination,
                    saveSidecar = vm.cameraSaveSidecar,
                    labTechEnabled = vm.cameraLabTech,
                    shotEv = evSlider,
                    rollId = vm.cameraActiveRollId,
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

    LaunchedEffect(controller, renderer) {
        controller.setFrameCalibrationListener { cal -> renderer.submitFrameCalibration(cal) }
    }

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
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    DisposableEffect(context) {
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val gravity = sm.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val listener = object : SensorEventListener {
            override fun onSensorChanged(ev: SensorEvent) {
                val gx = ev.values[0]
                val gy = ev.values[1]
                val rawDeg = Math.toDegrees(atan2(gx.toDouble(), gy.toDouble())).toFloat()
                val nearest = (rawDeg / 90f).roundToInt() * 90f
                val delta = rawDeg - nearest
                tiltDegrees = tiltDegrees * 0.78f + delta * 0.22f
            }
            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
        }
        if (gravity != null) sm.registerListener(listener, gravity, SensorManager.SENSOR_DELAY_UI)
        onDispose { sm.unregisterListener(listener) }
    }

    LaunchedEffect(vm.cameraShaderLuts) { renderer.setLuts(vm.cameraShaderLuts) }
    LaunchedEffect(vm.cameraLiveFx, vm.cameraEdit.finish) {
        renderer.setLiveEffects(vm.cameraLiveFx, vm.cameraEdit.finish)
    }

    val activeStockForCal = catalog.stocks.getOrElse(vm.cameraEdit.index) { catalog.stocks.first() }
    val viewfinderDaylightGate = (selectedRawOpt != null) &&
        (vm.cameraEdit.oneLight || activeStockForCal.usesLabTiming)
    LaunchedEffect(viewfinderDaylightGate) {
        renderer.setDaylightGate(viewfinderDaylightGate)
    }

    LaunchedEffect(activeLens?.openCameraId, activeLens?.physicalCameraId) {
        renderer.resetCalibration()
    }

    LaunchedEffect(geometry) { renderer.setPreviewGeometry(geometry) }
    LaunchedEffect(surfaceReady, isResumed, activeLens, selectedRawOpt, hasPermission) {
        if (surfaceReady && isResumed && hasPermission && activeLens != null) {
            controller.resume(activeLens, selectedRawOpt)
        }
    }

    LaunchedEffect(vm.shutterTrigger) {
        if (vm.shutterTrigger > 0 && hasPermission && isResumed && !isCapturing) {
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            controller.capture(captureRotation, allowJpegFallback = !vm.cameraCombo.keepRaw)
        }
    }

    DisposableEffect(view) {
        val displays = context.getSystemService(DisplayManager::class.java)
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayChanged(displayId: Int) {
                val display = view.display ?: return
                if (display.displayId == displayId) displayDegrees = display.rotation * 90
            }
            override fun onDisplayAdded(displayId: Int) = Unit
            override fun onDisplayRemoved(displayId: Int) = Unit
        }
        displays.registerDisplayListener(listener, null)
        view.display?.let { displayDegrees = it.rotation * 90 }
        onDispose { displays.unregisterDisplayListener(listener) }
    }

    DisposableEffect(Unit) {
        val orientListener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == ORIENTATION_UNKNOWN) return
                deviceDegrees = ((orientation + 45) / 90 * 90) % 360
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
            .displayCutoutPadding()
            .navigationBarsPadding(),
    ) {
        if (!hasPermission) {
            Column(
                modifier = Modifier.fillMaxSize().padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                FilmComputerMark(size = 40.dp)
                Spacer(Modifier.height(16.dp))
                Text("Camera access required", fontSize = 18.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                Spacer(Modifier.height(8.dp))
                Text("Film Computer captures linear Camera2 RAW frames in native spectral film simulation.", color = palette.ink2, fontSize = 13.sp)
                Spacer(Modifier.height(22.dp))
                Button(
                    onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) },
                    colors = ButtonDefaults.buttonColors(containerColor = palette.coral, contentColor = Color(0xFF0A0A0C)),
                    shape = RoundedCornerShape(7.dp),
                ) { Text("Allow camera", fontWeight = FontWeight.SemiBold) }
                Spacer(Modifier.height(8.dp))
                TextButton(onClick = { vm.route = Route.Library }) { Text("Back to Library", color = palette.ink2) }
            }
            return
        }

        CameraLayout(telemetry = {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(46.dp)
                    .background(palette.rail)
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { vm.route = Route.Library }, modifier = Modifier.size(36.dp)) {
                    Icon(Icons.Default.Close, "Exit camera", tint = palette.ink2, modifier = Modifier.size(18.dp))
                }

                Row(
                    modifier = Modifier.weight(1f).horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TelemetryTap(vm.cameraCombo.shortLabel, highlight = !vm.cameraCombo.keepRaw) {
                        val entries = CaptureCombo.entries
                        vm.setCameraComboMode(entries[(entries.indexOf(vm.cameraCombo) + 1) % entries.size])
                    }
                    TelemetryPipe()
                    TelemetryTap(
                        selectedRawOpt?.label ?: if (!vm.cameraCombo.keepRaw) "JPG SRC" else "NO RAW",
                        highlight = selectedRawOpt?.isMaxResolutionMode == true,
                    ) {
                        val opts = activeLens?.rawSizes ?: emptyList()
                        if (opts.size > 1) {
                            val nextOpt = opts[(opts.indexOf(selectedRawOpt).coerceAtLeast(0) + 1) % opts.size]
                            selectedRawOpt = nextOpt
                            vm.setCameraRawMpPreference(nextOpt.label)
                        } else showSensorDialog = true
                    }
                    TelemetryPipe()
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                        modifier = Modifier
                            .clickable { vm.setCameraLiveFxEnabled(!vm.cameraLiveFx) }
                            .padding(horizontal = 8.dp, vertical = 6.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(if (vm.cameraLiveFx) palette.coral else palette.ink3.copy(0.45f)),
                        )
                        Text(
                            "G+H",
                            fontSize = 10.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.Medium,
                            color = if (vm.cameraLiveFx) palette.ink else palette.ink3,
                        )
                    }
                    TelemetryPipe()
                    TelemetryTap(vm.cameraAspect.label, highlight = vm.cameraAspect == CameraAspect.XPAN_65_24) {
                        val entries = CameraAspect.entries
                        vm.setCameraAspectPreset(entries[(entries.indexOf(vm.cameraAspect) + 1) % entries.size])
                    }
                }

                IconButton(onClick = { vm.setCameraGrid(!vm.cameraShowGrid) }, modifier = Modifier.size(34.dp)) {
                    Icon(
                        if (vm.cameraShowGrid) Icons.Default.GridOn else Icons.Default.GridOff,
                        "Grid",
                        tint = if (vm.cameraShowGrid) palette.ink2 else palette.ink3.copy(0.45f),
                        modifier = Modifier.size(16.dp),
                    )
                }
                IconButton(onClick = { showSensorDialog = true }, modifier = Modifier.size(34.dp)) {
                    Icon(Icons.Default.MoreHoriz, "Camera & Backup Settings", tint = palette.ink2, modifier = Modifier.size(18.dp))
                }
            }
            HairlineDivider()
        }, viewfinder = {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black)
                    .pointerInput(geometry) {
                        detectTapGestures { pt ->
                            val bounds = geometry.viewport(size.width, size.height)
                            val (x, y) = geometry.focusPoint(bounds, pt.x, pt.y) ?: return@detectTapGestures
                            focusPoint = pt
                            controller.tapToFocus(x, y)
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

                Canvas(modifier = Modifier.fillMaxSize()) {
                    val bounds = geometry.viewport(size.width.roundToInt(), size.height.roundToInt())
                    val frameW = bounds.w * crop.w.toFloat()
                    val frameH = bounds.h * crop.h.toFloat()
                    val fx = bounds.x + bounds.w * crop.x.toFloat()
                    val fy = bounds.y + bounds.h * crop.y.toFloat()

                    val mask = Path().apply {
                        fillType = PathFillType.EvenOdd
                        addRect(Rect(0f, 0f, size.width, size.height))
                        addRect(Rect(fx, fy, fx + frameW, fy + frameH))
                    }
                    drawPath(mask, Color(0xC7070709))

                    drawRect(Color.White.copy(alpha = 0.24f), Offset(fx, fy), Size(frameW, frameH), style = Stroke(0.8.dp.toPx()))

                    // Brightline rangefinder L-brackets
                    val arm = 12.dp.toPx()
                    val bs = 1.6.dp.toPx()
                    val bc = Color(0xE8F3F2EE)
                    drawLine(bc, Offset(fx, fy), Offset(fx + arm, fy), bs)
                    drawLine(bc, Offset(fx, fy), Offset(fx, fy + arm), bs)
                    drawLine(bc, Offset(fx + frameW, fy), Offset(fx + frameW - arm, fy), bs)
                    drawLine(bc, Offset(fx + frameW, fy), Offset(fx + frameW, fy + arm), bs)
                    drawLine(bc, Offset(fx, fy + frameH), Offset(fx + arm, fy + frameH), bs)
                    drawLine(bc, Offset(fx, fy + frameH), Offset(fx, fy + frameH - arm), bs)
                    drawLine(bc, Offset(fx + frameW, fy + frameH), Offset(fx + frameW - arm, fy + frameH), bs)
                    drawLine(bc, Offset(fx + frameW, fy + frameH), Offset(fx + frameW, fy + frameH - arm), bs)

                    if (vm.cameraShowGrid) {
                        for (i in 1..2) {
                            val gx = fx + frameW * (i / 3f)
                            val gy = fy + frameH * (i / 3f)
                            drawLine(Color.White.copy(alpha = 0.16f), Offset(gx, fy), Offset(gx, fy + frameH), 0.7.dp.toPx())
                            drawLine(Color.White.copy(alpha = 0.16f), Offset(fx, gy), Offset(fx + frameW, gy), 0.7.dp.toPx())
                        }
                    }

                    // Minimal electronic horizon level
                    if (abs(tiltDegrees) < 25f) {
                        val cx = fx + frameW * 0.5f
                        val cy = fy + frameH * 0.5f
                        val isLevel = abs(tiltDegrees) <= 1.2f
                        val lvlColor = if (isLevel) palette.coral else Color.White.copy(alpha = 0.42f)
                        val rad = Math.toRadians((if (sideways) 90.0 else 0.0) - tiltDegrees)
                        val halfLen = 22.dp.toPx()
                        val gap = 6.dp.toPx()
                        val dx = cos(rad).toFloat()
                        val dy = sin(rad).toFloat()
                        drawLine(lvlColor, Offset(cx - dx * halfLen, cy - dy * halfLen), Offset(cx - dx * gap, cy - dy * gap), if (isLevel) 1.6.dp.toPx() else 1.dp.toPx())
                        drawLine(lvlColor, Offset(cx + dx * gap, cy + dy * gap), Offset(cx + dx * halfLen, cy + dy * halfLen), if (isLevel) 1.6.dp.toPx() else 1.dp.toPx())
                        val axis = if (sideways) Offset(0f, 1f) else Offset(1f, 0f)
                        val center = Offset(cx, cy)
                        val outer = axis * (halfLen + 5.dp.toPx())
                        val inner = axis * (halfLen + 1.dp.toPx())
                        drawLine(Color.White.copy(0.26f), center - outer, center - inner, 1.dp.toPx())
                        drawLine(Color.White.copy(0.26f), center + inner, center + outer, 1.dp.toPx())
                    }

                    // Focus reticle
                    focusPoint?.let { fp ->
                        val h = 24.dp.toPx()
                        val a = 7.dp.toPx()
                        val s = 1.8.dp.toPx()
                        drawLine(palette.coral, Offset(fp.x - h, fp.y - h), Offset(fp.x - h + a, fp.y - h), s)
                        drawLine(palette.coral, Offset(fp.x - h, fp.y - h), Offset(fp.x - h, fp.y - h + a), s)
                        drawLine(palette.coral, Offset(fp.x + h, fp.y - h), Offset(fp.x + h - a, fp.y - h), s)
                        drawLine(palette.coral, Offset(fp.x + h, fp.y - h), Offset(fp.x + h, fp.y - h + a), s)
                        drawLine(palette.coral, Offset(fp.x - h, fp.y + h), Offset(fp.x - h + a, fp.y + h), s)
                        drawLine(palette.coral, Offset(fp.x - h, fp.y + h), Offset(fp.x - h, fp.y + h - a), s)
                        drawLine(palette.coral, Offset(fp.x + h, fp.y + h), Offset(fp.x + h - a, fp.y + h), s)
                        drawLine(palette.coral, Offset(fp.x + h, fp.y + h), Offset(fp.x + h, fp.y + h - a), s)
                    }
                }

                // Smoked-glass HUD status pill (stock · gate · mounted filter · roll)
                Row(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(horizontal = 12.dp, vertical = 10.dp)
                        .clip(CircleShape)
                        .background(palette.glass)
                        .border(1.dp, palette.glassLine, CircleShape)
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val activeStock = catalog.stocks.getOrElse(vm.cameraEdit.index) { catalog.stocks.first() }
                    Text(
                        "${activeStock.name.uppercase()} · ${vm.cameraEdit.finish.gateMm.toInt()}MM",
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 0.9.sp,
                        color = palette.ink,
                    )
                    vm.cameraEdit.lens?.let { lf ->
                        Text(
                            "${lf.code} ${lf.compensation}",
                            fontSize = 8.5.sp,
                            fontFamily = FontFamily.Monospace,
                            letterSpacing = 0.6.sp,
                            color = palette.coral,
                        )
                    }
                    val roll = vm.cameraActiveRollId?.let { id -> vm.index.rolls.firstOrNull { it.id == id } }
                    if (roll != null) {
                        Text(
                            roll.name.uppercase(),
                            fontSize = 8.5.sp,
                            fontFamily = FontFamily.Monospace,
                            letterSpacing = 0.7.sp,
                            color = palette.ink2,
                        )
                    }
                }

                // Inline physical multi-coated optical glass filter ring tray
                androidx.compose.animation.AnimatedVisibility(
                    visible = showFilterTray,
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                ) {
                    Column(modifier = Modifier.fillMaxWidth().background(Color(0xEB0E0E12))) {
                        HairlineDivider()
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .padding(horizontal = 10.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val noneSelected = vm.cameraEdit.lens == null
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.clickable {
                                    if (vm.cameraEdit.lens != null) {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        renderer.triggerFilterWipe(null)
                                        vm.updateCameraEdit { it.withLens(null) }
                                    }
                                },
                            ) {
                                MachinedFilterRing(
                                    filter = null,
                                    seated = false,
                                    size = 34.dp,
                                    modifier = Modifier.border(
                                        width = if (noneSelected) 1.5.dp else 0.dp,
                                        color = if (noneSelected) palette.coral else Color.Transparent,
                                        shape = CircleShape,
                                    ),
                                )
                                Spacer(Modifier.height(3.dp))
                                Text(
                                    "Bare",
                                    fontSize = 8.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (noneSelected) palette.coral else palette.ink2,
                                )
                            }

                            LensFilter.entries.forEach { lf ->
                                val seated = vm.cameraEdit.lens == lf
                                val ringRot by animateFloatAsState(if (seated) 0f else -28f, tween(340), label = "crot_${lf.code}")
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    modifier = Modifier.clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        val next = if (seated) null else lf
                                        renderer.triggerFilterWipe(next?.rgbHex)
                                        vm.updateCameraEdit { it.withLens(next) }
                                    },
                                ) {
                                    MachinedFilterRing(
                                        filter = lf,
                                        seated = false,
                                        size = 34.dp,
                                        modifier = Modifier.graphicsLayer {
                                            rotationZ = ringRot
                                            scaleX = if (seated) 1.12f else 1f
                                            scaleY = if (seated) 1.12f else 1f
                                        },
                                    )
                                    Spacer(Modifier.height(3.dp))
                                    Text(
                                        lf.code,
                                        fontSize = 8.5.sp,
                                        fontFamily = FontFamily.Monospace,
                                        fontWeight = if (seated) FontWeight.SemiBold else FontWeight.Normal,
                                        color = if (seated) palette.coral else palette.ink2,
                                    )
                                }
                            }

                            IconButton(
                                onClick = { showFilterData = vm.cameraEdit.lens ?: LensFilter.WARM_LIGHT },
                                modifier = Modifier.size(32.dp),
                            ) {
                                Icon(Icons.Default.Description, "Bayonet & Filter spec sheet", tint = palette.ink2, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }

                if (flashAlpha > 0f) {
                    Box(modifier = Modifier.fillMaxSize().background(Color.White.copy(alpha = flashAlpha)))
                }
            }
        }, controls = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .verticalScroll(rememberScrollState())
                    .padding(top = 8.dp, bottom = 14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
            ) {
                // Row 1: Aspect switcher · Filter ring button · Optical lenses
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        listOf(CameraAspect.XPAN_65_24, CameraAspect.FOUR_THREE).forEach { a ->
                            OpticalPill(
                                text = a.label,
                                active = vm.cameraAspect == a,
                                onClick = {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    vm.setCameraAspectPreset(a)
                                },
                            )
                        }

                        val mounted = vm.cameraEdit.lens
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(if (mounted != null || showFilterTray) palette.elev else palette.surface)
                                .border(1.dp, if (mounted != null || showFilterTray) palette.coral else palette.line, RoundedCornerShape(6.dp))
                                .clickable { showFilterTray = !showFilterTray }
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                        ) {
                            MachinedFilterRing(filter = mounted, seated = false, size = 18.dp)
                            Text(
                                mounted?.code ?: "FILTER",
                                fontSize = 9.5.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = if (mounted != null || showFilterTray) FontWeight.SemiBold else FontWeight.Medium,
                                color = if (mounted != null || showFilterTray) palette.coral else palette.ink2,
                            )
                        }
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(start = 10.dp)) {
                        lenses.forEachIndexed { idx, lens ->
                            val sel = idx == selectedLensIdx
                            Box(
                                modifier = Modifier
                                    .size(30.dp)
                                    .clip(CircleShape)
                                    .background(if (sel) palette.invBg else Color.Transparent)
                                    .border(1.dp, if (sel) palette.invBg else palette.lineStrong, CircleShape)
                                    .clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        selectedLensIdx = idx
                                        vm.setCameraLensPreference(lens.zoomLabel)
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    lens.zoomLabel,
                                    fontSize = 9.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                                    color = if (sel) palette.invInk else palette.ink2,
                                )
                            }
                        }
                    }
                }

                // Row 2: Etched 41-tick Optical Caliper EV ruler (-2 .. +2 EV)
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        String.format(Locale.US, "%+.1f", evSlider),
                        fontSize = 11.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (abs(evSlider) > 0.05f) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (abs(evSlider) > 0.05f) palette.coral else palette.ink2,
                        modifier = Modifier
                            .width(38.dp)
                            .clickable {
                                evSlider = 0f
                                controller.setExposureCompensation(0)
                            },
                    )
                    OpticalCaliperSlider(
                        value = evSlider,
                        minVal = -2f,
                        maxVal = 2f,
                        defaultVal = 0f,
                        focused = true,
                        step = 1f / 3f,
                        onChange = { v ->
                            evSlider = v
                            val step = activeLens?.aeCompStep?.toFloat()?.takeIf { it > 0f } ?: (1f / 6f)
                            controller.setExposureCompensation((v / step).roundToInt())
                        },
                        modifier = Modifier.weight(1f),
                    )
                    Text("EV", fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                }

                // Row 3: Architectural film stock underline strip
                val orderedStocks = remember(catalog) { catalog.groupedStocks().flatMap { it.second } }
                LazyRow(
                    contentPadding = PaddingValues(horizontal = 14.dp),
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    items(orderedStocks, key = { (_, s) -> s.id }) { (idx, stock) ->
                        val sel = vm.cameraEdit.index == idx && vm.cameraEdit.virtual == null
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier.clickable {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                vm.updateCameraEdit {
                                    it.copy(
                                        index = idx,
                                        virtual = null,
                                        paper = if (it.index == idx && stock.paper) it.paper else null,
                                        oneLight = if (stock.hasOneLightEnlarger) it.oneLight else false,
                                    )
                                }
                            },
                        ) {
                            Text(
                                stock.name,
                                fontSize = 12.sp,
                                fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                                letterSpacing = (-0.2).sp,
                                color = if (sel) palette.ink else palette.ink3,
                                modifier = Modifier.padding(vertical = 3.dp),
                            )
                            Box(
                                modifier = Modifier
                                    .width(24.dp)
                                    .height(2.dp)
                                    .background(if (sel) palette.ink else Color.Transparent),
                            )
                        }
                    }
                }

                // Row 4: Contact thumbnail | Machined shutter release | Film settings
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Box(
                        modifier = Modifier
                            .size(46.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(palette.surface)
                            .border(1.dp, palette.lineStrong, RoundedCornerShape(4.dp))
                            .clickable {
                                val fid = vm.lastCapturedFrameId
                                val galleryUri = vm.lastCapturedGalleryUri
                                when {
                                    fid != null -> vm.openDevelop(fid)
                                    galleryUri != null -> {
                                        val intent = Intent(Intent.ACTION_VIEW).apply {
                                            setDataAndType(galleryUri, vm.lastCapturedGalleryMime ?: "image/heic")
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        }
                                        runCatching { context.startActivity(intent) }
                                            .onFailure { vm.showMessage("Saved to ${vm.cameraPrintDestination.relativePath}.") }
                                    }
                                    else -> vm.frames.firstOrNull()?.id?.let { vm.openDevelop(it) }
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        vm.lastCapturedThumb?.let { bmp ->
                            Image(bmp.asImageBitmap(), "Last shot", contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                        }
                        if (vm.cameraDevelopingCount > 0) {
                            Box(
                                modifier = Modifier.fillMaxSize().background(Color.Black.copy(0.55f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(color = palette.coral, strokeWidth = 1.8.dp, modifier = Modifier.size(18.dp))
                            }
                        }
                    }

                    // Machined shutter release with satin-silver cap & threaded cable-release coral socket
                    Box(
                        modifier = Modifier
                            .size(76.dp)
                            .graphicsLayer { scaleX = shutterScale; scaleY = shutterScale }
                            .clip(CircleShape)
                            .clickable(enabled = !isCapturing) {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                controller.capture(captureRotation, allowJpegFallback = !vm.cameraCombo.keepRaw)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            val r = size.minDimension * 0.5f
                            val c = Offset(size.width * 0.5f, size.height * 0.5f)
                            drawCircle(
                                brush = Brush.linearGradient(
                                    colors = listOf(Color(0xFF424348), Color(0xFF1D1E21), Color(0xFF0E0F11)),
                                    start = Offset(c.x, 0f),
                                    end = Offset(c.x, size.height),
                                ),
                                radius = r,
                                center = c,
                            )
                            drawCircle(
                                color = if (isCapturing) palette.coral else Color.White.copy(alpha = 0.28f),
                                radius = r - 0.8f,
                                center = c,
                                style = Stroke(width = if (isCapturing) 2.2f else 1.2f),
                            )
                            drawCircle(color = Color(0xFF08080A), radius = r * 0.84f, center = c)
                            val capR = r * 0.75f
                            drawCircle(
                                brush = Brush.radialGradient(
                                    colors = if (isCapturing) {
                                        listOf(
                                            lerp(palette.coral, Color.White, 0.2f),
                                            palette.coral,
                                            lerp(palette.coral, Color.Black, 0.22f),
                                        )
                                    } else {
                                        listOf(Color(0xFFFCFBF7), Color(0xFFE7E6E0), Color(0xFFC5C4BE))
                                    },
                                    center = Offset(c.x - capR * 0.16f, c.y - capR * 0.18f),
                                    radius = capR * 1.35f,
                                ),
                                radius = capR,
                                center = c,
                            )
                            drawCircle(
                                color = Color.Black.copy(alpha = if (isCapturing) 0.25f else 0.14f),
                                radius = capR * 0.86f,
                                center = c,
                                style = Stroke(width = 1f),
                            )
                            drawCircle(
                                color = if (isCapturing) Color(0xFF141414) else palette.coral,
                                radius = r * 0.145f,
                                center = c,
                            )
                            drawCircle(
                                color = Color.Black.copy(alpha = 0.26f),
                                radius = r * 0.145f,
                                center = c,
                                style = Stroke(width = 1f),
                            )
                        }
                    }

                    IconButton(
                        onClick = { showFinishSheet = true },
                        modifier = Modifier
                            .size(46.dp)
                            .clip(CircleShape)
                            .background(palette.surface)
                            .border(1.dp, palette.lineStrong, CircleShape),
                    ) {
                        Icon(Icons.Default.Tune, "Film settings & filters", tint = palette.ink, modifier = Modifier.size(20.dp))
                    }
                }
            }
        })
    }

    if (showFinishSheet) {
        StockAndFinishSheet(
            vm = vm,
            edit = vm.cameraEdit,
            frame = null,
            isRaw = selectedRawOpt != null,
            onUpdateEdit = { fn ->
                val oldLens = vm.cameraEdit.lens
                vm.updateCameraEdit(fn)
                val newLens = vm.cameraEdit.lens
                if (newLens != oldLens) renderer.triggerFilterWipe(newLens?.rgbHex)
            },
            onOpenStockLab = null,
            onOpenFilterData = { lf -> showFinishSheet = false; showFilterData = lf },
            onDismiss = { showFinishSheet = false },
        )
    }

    showFilterData?.let { lf ->
        FilterDataSheetModal(
            initialFilter = lf,
            mounted = vm.cameraEdit.lens,
            stock = activeStockForCal,
            proofBitmap = null,
            showBayonet = true,
            onMount = { m ->
                renderer.triggerFilterWipe(m?.rgbHex)
                vm.updateCameraEdit { it.withLens(m) }
            },
            onDismiss = { showFilterData = null },
        )
    }

    if (showSensorDialog) {
        AlertDialog(
            onDismissRequest = { showSensorDialog = false },
            containerColor = palette.rail,
            title = { Text("Camera & Backup Settings", color = palette.ink) },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    SectionCaption("Capture format")
                    CaptureCombo.entries.forEach { combo ->
                        val sel = vm.cameraCombo == combo
                        val shape = RoundedCornerShape(6.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(if (sel) palette.elev else palette.surface)
                                .border(1.dp, if (sel) palette.invBg else palette.line, shape)
                                .clickable { vm.setCameraComboMode(combo) }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(modifier = Modifier.width(2.5.dp).height(24.dp).background(if (sel) palette.coral else Color.Transparent))
                            Column {
                                Text(combo.label, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) palette.ink else palette.ink2)
                                Text(combo.detail, fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                            }
                        }
                    }

                    HairlineDivider()

                    SectionCaption("Camera developed (HEIC / JPEG)")
                    PrintSaveDestination.entries.forEach { dest ->
                        val sel = vm.cameraPrintDestination == dest
                        val shape = RoundedCornerShape(6.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .alpha(if (vm.cameraCombo.saveCompanion) 1f else 0.45f)
                                .clip(shape)
                                .background(if (sel) palette.elev else palette.surface)
                                .border(1.dp, if (sel) palette.invBg else palette.line, shape)
                                .clickable { vm.setCameraPrintDest(dest) }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(modifier = Modifier.width(2.5.dp).height(24.dp).background(if (sel) palette.coral else Color.Transparent))
                            Column {
                                Text(dest.label, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) palette.ink else palette.ink2)
                                Text(dest.detail, fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                            }
                        }
                    }

                    HairlineDivider()

                    SectionCaption("Camera RAW (.dng)")
                    if (!vm.cameraCombo.keepRaw) {
                        Text(
                            "Skipped in HEIC only mode — temporary RAW is discarded after spectral development.",
                            fontSize = 10.sp,
                            fontFamily = FontFamily.Monospace,
                            color = palette.coral,
                        )
                    }
                    DngSaveDestination.entries.forEach { dest ->
                        val sel = vm.cameraDngDestination == dest
                        val shape = RoundedCornerShape(6.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .alpha(if (vm.cameraCombo.keepRaw) 1f else 0.45f)
                                .clip(shape)
                                .background(if (sel) palette.elev else palette.surface)
                                .border(1.dp, if (sel) palette.invBg else palette.line, shape)
                                .clickable { vm.setCameraDngDest(dest) }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(modifier = Modifier.width(2.5.dp).height(24.dp).background(if (sel) palette.coral else Color.Transparent))
                            Column {
                                Text(dest.label, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) palette.ink else palette.ink2)
                                Text(dest.detail, fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                            }
                        }
                    }

                    HairlineDivider()

                    SectionCaption("RAW Edit Backup (.film.json)")
                    val linkedPath = vm.linkedFolderPath
                    val linkShape = RoundedCornerShape(6.dp)
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(linkShape)
                            .background(palette.surface)
                            .border(1.dp, if (linkedPath != null) palette.coral else palette.line, linkShape)
                            .clickable {
                                showSensorDialog = false
                                backupFolderPicker.launch(vm.editBackup.initialPickerUri())
                            }
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            if (linkedPath != null) "Side-by-side: $linkedPath"
                            else "Link Pictures/Film Computer/ for side-by-side .film.json",
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (linkedPath != null) palette.coral else palette.ink,
                        )
                        Text(
                            if (linkedPath != null) "Tap to change · live edits saved next to every RAW"
                            else "Currently auto-mirroring edits to ${FilmStoragePaths.DOCS_ROOT}",
                            fontSize = 9.5.sp,
                            fontFamily = FontFamily.Monospace,
                            color = palette.ink3,
                        )
                    }

                    TextButton(
                        onClick = { vm.syncLibraryRawsToExternal(); showSensorDialog = false },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("Sync all RAWs & edits now", fontSize = 11.sp, color = palette.coral)
                    }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("Lab Tech auto-assist", fontSize = 13.sp, color = palette.ink)
                            Text("Off by default for WYSIWYG viewfinder prints", fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                        }
                        OpticalMeterSwitch(
                            checked = vm.cameraLabTech,
                            onCheckedChange = { vm.setCameraLabTechEnabled(it) },
                        )
                    }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Live grain & halation", fontSize = 13.sp, color = palette.ink)
                        OpticalMeterSwitch(
                            checked = vm.cameraLiveFx,
                            onCheckedChange = { vm.setCameraLiveFxEnabled(it) },
                        )
                    }

                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Export .film.json sidecar", fontSize = 13.sp, color = palette.ink)
                        OpticalMeterSwitch(
                            checked = vm.cameraSaveSidecar,
                            onCheckedChange = { vm.setCameraSidecar(it) },
                        )
                    }

                    HairlineDivider()
                    SectionCaption("Detected back lenses")
                    lenses.forEach { l ->
                        val shape = RoundedCornerShape(6.dp)
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(palette.surface)
                                .border(1.dp, palette.line, shape)
                                .padding(8.dp),
                        ) {
                            Text(
                                "${l.zoomLabel} (${l.eq35Mm} mm eq · id ${l.physicalCameraId ?: l.openCameraId})",
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = palette.ink,
                            )
                            if (l.rawSizes.isEmpty()) {
                                Text("RAW_SENSOR: not exposed", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                            } else {
                                l.rawSizes.forEach { opt ->
                                    Text(
                                        "  RAW ${opt.size.width}×${opt.size.height} (${opt.label})",
                                        fontSize = 10.sp,
                                        fontFamily = FontFamily.Monospace,
                                        color = palette.ink2,
                                    )
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showSensorDialog = false }) { Text("Done", color = palette.coral) } },
        )
    }
}

@Composable
private fun CameraLayout(
    telemetry: @Composable () -> Unit,
    viewfinder: @Composable () -> Unit,
    controls: @Composable () -> Unit,
) {
    Layout(
        content = {
            Column { telemetry() }
            viewfinder()
            controls()
        },
        modifier = Modifier.fillMaxSize(),
    ) { (header, preview, deck), constraints ->
        val width = constraints.maxWidth
        val height = constraints.maxHeight
        val wide = width > height && width >= 480.dp.roundToPx()
        val panelWidth = if (wide) minOf(width / 2, 380.dp.roundToPx()) else width
        val top = header.measure(Constraints.fixedWidth(panelWidth))
        val remaining = (height - top.height).coerceAtLeast(0)
        val panel = deck.measure(
            if (wide) Constraints.fixed(panelWidth, remaining)
            else Constraints.fixedWidth(panelWidth).copy(maxHeight = remaining * 2 / 3),
        )
        val image = preview.measure(
            if (wide) Constraints.fixed(width - panelWidth, height)
            else Constraints.fixed(width, remaining - panel.height),
        )
        layout(width, height) {
            top.place(width - panelWidth, 0)
            image.place(0, if (wide) 0 else top.height)
            panel.place(width - panelWidth, height - panel.height)
        }
    }
}

@Composable
private fun TelemetryTap(text: String, highlight: Boolean, onClick: () -> Unit) {
    val palette = LocalOpticalPalette.current
    Text(
        text = text,
        fontSize = 10.sp,
        fontFamily = FontFamily.Monospace,
        fontWeight = FontWeight.Medium,
        letterSpacing = 0.6.sp,
        color = if (highlight) palette.coral else palette.ink,
        modifier = Modifier
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 6.dp),
    )
}

@Composable
private fun TelemetryPipe() {
    val palette = LocalOpticalPalette.current
    Box(modifier = Modifier.width(1.dp).height(12.dp).background(palette.lineStrong))
}
