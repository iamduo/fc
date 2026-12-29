package studio.filmcomputer.android.camera

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.DngCreator
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.MeteringRectangle
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.hardware.camera2.params.TonemapCurve
import android.media.Image
import android.media.ImageReader
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Serialized Camera2 controller with:
 * - Lifecycle-aware pause/resume (prevents ERROR_CAMERA_DISABLED on screen lock/background)
 * - Clean close->onClosed->open handoff (prevents double-open races on Samsung One UI HAL)
 * - Physical lens switching (e.g. S24 Ultra 0.6x / 1x / 3x / 5x)
 * - Standard & ULTRA_HIGH_RESOLUTION_SENSOR RAW_SENSOR capture + DngCreator pairing
 */
class SpectralCameraController(
    private val context: Context,
    private val onStatus: (String) -> Unit,
    private val onCaptureStarted: () -> Unit,
    private val onCaptured: (File, Boolean) -> Unit,
    private val onCaptureFinished: () -> Unit,
) {
    private val tag = "SpectralCameraCtrl"
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null
    private val sessionExecutor = Executors.newSingleThreadExecutor()

    private val isPaused = AtomicBoolean(false)
    private val openToken = AtomicLong(0L)
    private val captureSeq = AtomicLong(0L)

    private var cameraDevice: CameraDevice? = null
    private var closingDevice: CameraDevice? = null
    private var pendingReopen: (() -> Unit)? = null

    private var captureSession: CameraCaptureSession? = null
    private var previewSurface: Surface? = null
    @Volatile
    private var surfaceTexture: SurfaceTexture? = null
    private var rawReader: ImageReader? = null
    private var jpegReader: ImageReader? = null
    private var characteristics: CameraCharacteristics? = null
    private var sensorCalibration: SensorDngCalibration? = null
    private var supportsPresetSrgbTonemap: Boolean = false
    private var srgbContrastTonemap: TonemapCurve? = null
    private var activeLens: CameraLensInfo? = null
    private var activeRawOption: RawSizeOption? = null
    private var aeCompIndex: Int = 0
    @Volatile
    private var frameCalibrationListener: ((FrameColorCalibration) -> Unit)? = null
    @Volatile
    private var exposureTelemetryListener: ((exposureTimeNs: Long?, iso: Int?) -> Unit)? = null
    private var lastCalLogNs: Long = 0L
    private var lastTelemetryUiNs: Long = 0L

    private val previewCaptureCallback = object : CameraCaptureSession.CaptureCallback() {
        override fun onCaptureCompleted(
            session: CameraCaptureSession,
            request: CaptureRequest,
            result: TotalCaptureResult,
        ) {
            val now = System.nanoTime()
            exposureTelemetryListener?.let { cb ->
                if (lastTelemetryUiNs == 0L || now - lastTelemetryUiNs > 160_000_000L) {
                    lastTelemetryUiNs = now
                    val expNs = result.get(android.hardware.camera2.CaptureResult.SENSOR_EXPOSURE_TIME)
                    val isoVal = result.get(android.hardware.camera2.CaptureResult.SENSOR_SENSITIVITY)
                    cb(expNs, isoVal)
                }
            }
            val listener = frameCalibrationListener ?: return
            val cal = ViewfinderCalibration.fromCaptureResult(sensorCalibration, result)
            listener(cal)

            if (lastCalLogNs == 0L || now - lastCalLogNs > 5_000_000_000L) {
                lastCalLogNs = now
                val w = cal.ispWhiteRgb?.let {
                    String.format(java.util.Locale.US, "[%.3f,%.3f,%.3f]", it[0], it[1], it[2])
                } ?: "n/a"
                val nPt = result.get(android.hardware.camera2.CaptureResult.SENSOR_NEUTRAL_COLOR_POINT)?.let {
                    String.format(java.util.Locale.US, "[%.3f,%.3f,%.3f]", it[0].toFloat(), it[1].toFloat(), it[2].toFloat())
                } ?: "n/a"
                val gObj = result.get(android.hardware.camera2.CaptureResult.COLOR_CORRECTION_GAINS)?.let {
                    String.format(java.util.Locale.US, "[%.3f,%.3f,%.3f]", it.red, 0.5f * (it.greenEven + it.greenOdd), it.blue)
                } ?: "n/a"
                val k = cal.camWbRec2020
                val kStr = String.format(
                    java.util.Locale.US,
                    "[%.2f,%.2f,%.2f; %.2f,%.2f,%.2f; %.2f,%.2f,%.2f]",
                    k[0], k[1], k[2], k[3], k[4], k[5], k[6], k[7], k[8],
                )
                val inv = cal.invTonemap
                val invStr = if (inv != null) {
                    val m = ViewfinderCalibration.INV_TONEMAP_SAMPLES / 2
                    String.format(
                        java.util.Locale.US,
                        "mid=[%.3f,%.3f,%.3f]",
                        inv[m],
                        inv[ViewfinderCalibration.INV_TONEMAP_SAMPLES + m],
                        inv[2 * ViewfinderCalibration.INV_TONEMAP_SAMPLES + m],
                    )
                } else "srgb"
                val tm = result.get(android.hardware.camera2.CaptureResult.TONEMAP_MODE)
                Log.i(
                    tag,
                    "Live VF cal: lens=${activeLens?.zoomLabel} fullIsp=${cal.usedFullIspCalibration} " +
                        "n=$nPt g=$gObj ispWhite=$w K=$kStr tm=$tm $invStr",
                )
            }
        }
    }

    private val pendingImages = ConcurrentHashMap<Long, Image>()
    private val pendingResults = ConcurrentHashMap<Long, TotalCaptureResult>()
    private var fallbackAttempted = false
    private var retryCount = 0

    @Synchronized
    fun startThread() {
        if (bgThread != null) return
        bgThread = HandlerThread("SpectralCameraBg").also { it.start() }
        bgHandler = Handler(bgThread!!.looper)
    }

    fun stopThread() {
        isPaused.set(true)
        openToken.incrementAndGet()
        val h = bgHandler
        if (h != null) {
            h.post { closeCameraLocked() }
            bgThread?.quitSafely()
            runCatching { bgThread?.join(1500) }
        }
        synchronized(this) {
            bgThread = null
            bgHandler = null
        }
    }

    fun setSurfaceTexture(st: SurfaceTexture?) {
        surfaceTexture = st
    }

    fun setFrameCalibrationListener(listener: ((FrameColorCalibration) -> Unit)?) {
        frameCalibrationListener = listener
    }

    fun setExposureTelemetryListener(listener: ((exposureTimeNs: Long?, iso: Int?) -> Unit)?) {
        exposureTelemetryListener = listener
    }

    fun pause() {
        isPaused.set(true)
        openToken.incrementAndGet()
        bgHandler?.post {
            pendingReopen = null
            closeCameraLocked()
        }
    }

    fun resume(lens: CameraLensInfo?, rawOption: RawSizeOption?) {
        isPaused.set(false)
        if (lens != null) {
            open(lens, rawOption)
        }
    }

    fun open(lens: CameraLensInfo, rawOption: RawSizeOption?, forceFallback: Boolean = false) {
        startThread()
        val handler = bgHandler ?: return
        val token = openToken.incrementAndGet()
        handler.post {
            if (isPaused.get() || token != openToken.get()) return@post
            val desiredRaw = if (forceFallback) lens.defaultRaw else (rawOption ?: lens.defaultRaw)
            // Skip redundant reopen if the exact same camera + RAW config is already open & active.
            if (cameraDevice != null && captureSession != null && !forceFallback &&
                activeLens?.openCameraId == lens.openCameraId &&
                activeLens?.physicalCameraId == lens.physicalCameraId &&
                activeRawOption == desiredRaw
            ) {
                return@post
            }

            retryCount = 0
            val doOpen = {
                if (!isPaused.get() && token == openToken.get()) {
                    openNowLocked(lens, desiredRaw, forceFallback, token)
                }
            }

            if (cameraDevice != null || closingDevice != null) {
                pendingReopen = doOpen
                if (cameraDevice != null) closeCameraLocked()
            } else {
                doOpen()
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun openNowLocked(lens: CameraLensInfo, rawOpt: RawSizeOption?, forceFallback: Boolean, token: Long) {
        val handler = bgHandler ?: return
        val st = surfaceTexture
        if (st == null) {
            Log.w(tag, "SurfaceTexture not ready yet; deferring open.")
            return
        }

        activeLens = lens
        activeRawOption = rawOpt
        fallbackAttempted = forceFallback

        st.setDefaultBufferSize(lens.previewSize.width, lens.previewSize.height)
        runCatching { previewSurface?.release() }
        previewSurface = Surface(st)

        characteristics = runCatching {
            cameraManager.getCameraCharacteristics(lens.physicalCameraId ?: lens.openCameraId)
        }.getOrNull()
        sensorCalibration = characteristics?.let { ViewfinderCalibration.fromCharacteristics(it) }
        val availTonemaps = characteristics?.get(CameraCharacteristics.TONEMAP_AVAILABLE_TONE_MAP_MODES) ?: IntArray(0)
        val maxCurvePts = characteristics?.get(CameraCharacteristics.TONEMAP_MAX_CURVE_POINTS) ?: 0
        when (ViewfinderCalibration.selectPreviewTonemap(availTonemaps, maxCurvePts)) {
            PreviewTonemapChoice.PRESET_SRGB -> {
                supportsPresetSrgbTonemap = true
                srgbContrastTonemap = null
            }
            PreviewTonemapChoice.CONTRAST_SRGB -> {
                supportsPresetSrgbTonemap = false
                val pts = ViewfinderCalibration.buildSrgbTonemapPoints(maxCurvePts.coerceAtMost(64))
                srgbContrastTonemap = TonemapCurve(pts, pts, pts)
            }
            PreviewTonemapChoice.HIGH_QUALITY -> {
                supportsPresetSrgbTonemap = false
                srgbContrastTonemap = null
            }
        }
        lastCalLogNs = 0L

        runCatching {
            cameraManager.openCamera(lens.openCameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    if (isPaused.get() || token != openToken.get()) {
                        closingDevice = camera
                        camera.close()
                        return
                    }
                    cameraDevice = camera
                    retryCount = 0
                    createSessionLocked(camera, lens, activeRawOption, token)
                }

                override fun onClosed(camera: CameraDevice) {
                    if (closingDevice === camera) closingDevice = null
                    if (cameraDevice === camera) cameraDevice = null
                    val next = pendingReopen
                    pendingReopen = null
                    if (next != null && !isPaused.get()) {
                        handler.post { next() }
                    }
                }

                override fun onDisconnected(camera: CameraDevice) {
                    if (cameraDevice === camera) cameraDevice = null
                    closingDevice = camera
                    runCatching { camera.close() }
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    Log.w(tag, "CameraDevice onError($error), paused=${isPaused.get()}")
                    if (cameraDevice === camera) cameraDevice = null
                    closingDevice = camera
                    runCatching { camera.close() }

                    // Ignore ERROR_CAMERA_DISABLED (3) if the app is backgrounding/locking.
                    if (isPaused.get()) return

                    // Transient handoff errors on Samsung HAL (in-use / disabled during unlock): retry once.
                    if ((error == ERROR_CAMERA_IN_USE || error == ERROR_CAMERA_DISABLED || error == ERROR_CAMERA_DEVICE) && retryCount < 1) {
                        retryCount++
                        handler.postDelayed({
                            if (!isPaused.get() && token == openToken.get()) {
                                openNowLocked(lens, rawOpt, forceFallback, token)
                            }
                        }, 300L)
                        return
                    }

                    val msg = when (error) {
                        ERROR_CAMERA_IN_USE -> "Camera is in use by another app."
                        ERROR_MAX_CAMERAS_IN_USE -> "Too many cameras in use."
                        ERROR_CAMERA_DISABLED -> "Camera temporarily unavailable (paused or restricted)."
                        ERROR_CAMERA_DEVICE -> "Camera hardware reset—tap lens to reopen."
                        else -> "Camera error ($error)."
                    }
                    onStatus(msg)
                }
            }, handler)
        }.onFailure { e ->
            if (!isPaused.get()) {
                onStatus("Could not open camera: ${e.message}")
            }
        }
    }

    private fun createSessionLocked(camera: CameraDevice, lens: CameraLensInfo, rawOpt: RawSizeOption?, token: Long) {
        val handler = bgHandler ?: return
        val pSurf = previewSurface ?: return
        val outputs = mutableListOf<OutputConfiguration>()

        val previewConfig = OutputConfiguration(pSurf).apply {
            if (lens.physicalCameraId != null) setPhysicalCameraId(lens.physicalCameraId)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && rawOpt?.isMaxResolutionMode == true) {
                addSensorPixelModeUsed(CameraMetadata.SENSOR_PIXEL_MODE_DEFAULT)
            }
        }
        outputs.add(previewConfig)

        if (rawOpt != null) {
            runCatching { rawReader?.close() }
            val reader = ImageReader.newInstance(rawOpt.size.width, rawOpt.size.height, ImageFormat.RAW_SENSOR, 2)
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireNextImage() ?: return@setOnImageAvailableListener
                val ts = img.timestamp
                val res = pendingResults.remove(ts)
                if (res != null) {
                    writeDngAndNotify(img, res)
                } else {
                    pendingImages[ts] = img
                }
            }, handler)
            rawReader = reader

            val rawConfig = OutputConfiguration(reader.surface).apply {
                if (lens.physicalCameraId != null) setPhysicalCameraId(lens.physicalCameraId)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    if (rawOpt.isMaxResolutionMode) {
                        addSensorPixelModeUsed(CameraMetadata.SENSOR_PIXEL_MODE_MAXIMUM_RESOLUTION)
                    } else {
                        addSensorPixelModeUsed(CameraMetadata.SENSOR_PIXEL_MODE_DEFAULT)
                    }
                }
            }
            outputs.add(rawConfig)
        } else {
            val sz = lens.jpegSizes.firstOrNull() ?: lens.previewSize
            runCatching { jpegReader?.close() }
            val reader = ImageReader.newInstance(sz.width, sz.height, ImageFormat.JPEG, 2)
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireNextImage() ?: return@setOnImageAvailableListener
                val tmpDir = File(context.cacheDir, "captures").apply { mkdirs() }
                val tmpFile = File(tmpDir, "cap_${System.currentTimeMillis()}_${captureSeq.incrementAndGet()}.jpg")
                try {
                    val buf = img.planes[0].buffer
                    val bytes = ByteArray(buf.remaining())
                    buf.get(bytes)
                    FileOutputStream(tmpFile).use { it.write(bytes) }
                    onCaptured(tmpFile, false)
                } catch (e: Exception) {
                    Log.e(tag, "JPEG capture write failed", e)
                    tmpFile.delete()
                    onStatus("Could not write capture: ${e.message}")
                } finally {
                    img.close()
                    onCaptureFinished()
                }
            }, handler)
            jpegReader = reader
            val jpegConfig = OutputConfiguration(reader.surface).apply {
                if (lens.physicalCameraId != null) setPhysicalCameraId(lens.physicalCameraId)
            }
            outputs.add(jpegConfig)
        }

        val config = SessionConfiguration(
            SessionConfiguration.SESSION_REGULAR,
            outputs,
            sessionExecutor,
            object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    if (isPaused.get() || token != openToken.get() || cameraDevice !== camera) {
                        runCatching { session.close() }
                        return
                    }
                    captureSession = session
                    startRepeatingPreviewLocked()
                }

                override fun onConfigureFailed(session: CameraCaptureSession) {
                    Log.w(tag, "Session configure failed (maxRes=${rawOpt?.isMaxResolutionMode})")
                    if (isPaused.get()) return
                    if (rawOpt?.isMaxResolutionMode == true && !fallbackAttempted) {
                        onStatus("Device HAL rejected ${rawOpt.label} RAW stream alongside preview; switched to standard RAW.")
                        open(lens, lens.defaultRaw, forceFallback = true)
                    } else {
                        onStatus("Camera session configuration failed.")
                    }
                }
            },
        )
        runCatching { camera.createCaptureSession(config) }
            .onFailure { e -> if (!isPaused.get()) onStatus("Session error: ${e.message}") }
    }

    private fun applyCalibratedPreviewControls(builder: CaptureRequest.Builder) {
        builder.set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
        builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
        builder.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
        builder.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
        builder.set(CaptureRequest.CONTROL_SCENE_MODE, CameraMetadata.CONTROL_SCENE_MODE_DISABLED)
        builder.set(CaptureRequest.CONTROL_EFFECT_MODE, CameraMetadata.CONTROL_EFFECT_MODE_OFF)
        builder.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, aeCompIndex)
        builder.set(CaptureRequest.COLOR_CORRECTION_MODE, CameraMetadata.COLOR_CORRECTION_MODE_HIGH_QUALITY)
        if (supportsPresetSrgbTonemap) {
            builder.set(CaptureRequest.TONEMAP_MODE, CameraMetadata.TONEMAP_MODE_PRESET_CURVE)
            builder.set(CaptureRequest.TONEMAP_PRESET_CURVE, CameraMetadata.TONEMAP_PRESET_CURVE_SRGB)
        } else if (srgbContrastTonemap != null) {
            builder.set(CaptureRequest.TONEMAP_MODE, CameraMetadata.TONEMAP_MODE_CONTRAST_CURVE)
            builder.set(CaptureRequest.TONEMAP_CURVE, srgbContrastTonemap)
        } else {
            builder.set(CaptureRequest.TONEMAP_MODE, CameraMetadata.TONEMAP_MODE_HIGH_QUALITY)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.set(CaptureRequest.SENSOR_PIXEL_MODE, CameraMetadata.SENSOR_PIXEL_MODE_DEFAULT)
        }
    }

    private fun startRepeatingPreviewLocked() {
        val cam = cameraDevice ?: return
        val session = captureSession ?: return
        val pSurf = previewSurface ?: return
        val handler = bgHandler ?: return
        runCatching {
            val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(pSurf)
                applyCalibratedPreviewControls(this)
            }
            session.setRepeatingRequest(req.build(), previewCaptureCallback, handler)
        }
    }

    fun setExposureCompensation(index: Int) {
        bgHandler?.post {
            val lens = activeLens ?: return@post
            aeCompIndex = index.coerceIn(lens.aeCompRange.lower, lens.aeCompRange.upper)
            startRepeatingPreviewLocked()
        }
    }

    fun tapToFocus(sensorX: Float, sensorY: Float) {
        bgHandler?.post {
            val cam = cameraDevice ?: return@post
            val session = captureSession ?: return@post
            val pSurf = previewSurface ?: return@post
            val chars = characteristics ?: return@post
            val handler = bgHandler ?: return@post
            val activeArray = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: return@post

            val width = activeArray.width()
            val height = activeArray.height()
            val regionW = (width * 0.16f).toInt().coerceIn(1, width)
            val regionH = (height * 0.16f).toInt().coerceIn(1, height)
            val rect = MeteringRectangle(
                activeArray.left + ((sensorX * width).toInt() - regionW / 2).coerceIn(0, width - regionW),
                activeArray.top + ((sensorY * height).toInt() - regionH / 2).coerceIn(0, height - regionH),
                regionW,
                regionH,
                MeteringRectangle.METERING_WEIGHT_MAX - 1,
            )

            runCatching {
                val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                    addTarget(pSurf)
                    applyCalibratedPreviewControls(this)
                    set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(rect))
                    set(CaptureRequest.CONTROL_AE_REGIONS, arrayOf(rect))
                    set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_AUTO)
                    set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_START)
                }
                session.capture(req.build(), null, handler)
            }
        }
    }

    fun capture(rotation: Int, allowJpegFallback: Boolean = false) {
        bgHandler?.post {
            val cam = cameraDevice ?: return@post
            val session = captureSession ?: return@post
            val reader = rawReader
            val fallbackJpeg = jpegReader
            val handler = bgHandler ?: return@post
            if (reader == null && (!allowJpegFallback || fallbackJpeg == null)) {
                onStatus("RAW_SENSOR is not available on this lens. Switch to HEIC only to shoot with it.")
                return@post
            }

            val rawOpt = activeRawOption
            onCaptureStarted()

            if (reader == null && fallbackJpeg != null) {
                runCatching {
                    val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                        addTarget(fallbackJpeg.surface)
                        set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                        set(CaptureRequest.CONTROL_CAPTURE_INTENT, CameraMetadata.CONTROL_CAPTURE_INTENT_STILL_CAPTURE)
                        set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                        set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
                        set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
                        set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, aeCompIndex)
                        set(CaptureRequest.JPEG_ORIENTATION, rotation)
                        set(CaptureRequest.JPEG_QUALITY, 98.toByte())
                    }
                    session.capture(req.build(), object : CameraCaptureSession.CaptureCallback() {
                        override fun onCaptureFailed(
                            session: CameraCaptureSession,
                            request: CaptureRequest,
                            failure: CaptureFailure,
                        ) {
                            onStatus("Capture failed (reason ${failure.reason}).")
                            onCaptureFinished()
                        }
                    }, handler)
                }.onFailure { e ->
                    onStatus("Capture error: ${e.message}")
                    onCaptureFinished()
                }
                return@post
            }

            val activeRawReader = reader ?: return@post
            runCatching {
                val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                    addTarget(activeRawReader.surface)
                    // The phone may turn before this request's image and result are paired.
                    setTag(rotation)
                    set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                    set(CaptureRequest.CONTROL_CAPTURE_INTENT, CameraMetadata.CONTROL_CAPTURE_INTENT_STILL_CAPTURE)
                    set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                    set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
                    set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
                    set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, aeCompIndex)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        val mode = if (rawOpt?.isMaxResolutionMode == true) {
                            CameraMetadata.SENSOR_PIXEL_MODE_MAXIMUM_RESOLUTION
                        } else {
                            CameraMetadata.SENSOR_PIXEL_MODE_DEFAULT
                        }
                        set(CaptureRequest.SENSOR_PIXEL_MODE, mode)
                    }
                }

                session.capture(req.build(), object : CameraCaptureSession.CaptureCallback() {
                    override fun onCaptureCompleted(
                        session: CameraCaptureSession,
                        request: CaptureRequest,
                        result: TotalCaptureResult,
                    ) {
                        val ts = result.get(android.hardware.camera2.CaptureResult.SENSOR_TIMESTAMP) ?: return
                        val img = pendingImages.remove(ts)
                        if (img != null) {
                            writeDngAndNotify(img, result)
                        } else {
                            pendingResults[ts] = result
                        }
                    }

                    override fun onCaptureFailed(
                        session: CameraCaptureSession,
                        request: CaptureRequest,
                        failure: CaptureFailure,
                    ) {
                        onStatus("RAW capture failed (reason ${failure.reason}).")
                        onCaptureFinished()
                    }
                }, handler)
            }.onFailure { e ->
                onStatus("Capture error: ${e.message}")
                onCaptureFinished()
            }
        }
    }

    private fun writeDngAndNotify(image: Image, result: TotalCaptureResult) {
        val chars = characteristics
        if (chars == null) {
            image.close()
            onCaptureFinished()
            return
        }
        val tmpDir = File(context.cacheDir, "captures").apply { mkdirs() }
        val tmpFile = File(tmpDir, "cap_${System.currentTimeMillis()}_${captureSeq.incrementAndGet()}.dng")
        try {
            val exifOrient = when (result.request.tag) {
                90 -> ExifInterface.ORIENTATION_ROTATE_90
                180 -> ExifInterface.ORIENTATION_ROTATE_180
                270 -> ExifInterface.ORIENTATION_ROTATE_270
                else -> ExifInterface.ORIENTATION_NORMAL
            }
            val boost = result.get(android.hardware.camera2.CaptureResult.CONTROL_POST_RAW_SENSITIVITY_BOOST)
            val iso = result.get(android.hardware.camera2.CaptureResult.SENSOR_SENSITIVITY)
            val expNs = result.get(android.hardware.camera2.CaptureResult.SENSOR_EXPOSURE_TIME)
            val aeComp = result.get(android.hardware.camera2.CaptureResult.CONTROL_AE_EXPOSURE_COMPENSATION)
            Log.i(
                tag,
                "Captured DNG: lens=${activeLens?.zoomLabel} iso=$iso expNs=$expNs postRawBoost=$boost aeComp=$aeComp",
            )
            DngCreator(chars, result).use { dng ->
                dng.setOrientation(exifOrient)
                FileOutputStream(tmpFile).use { out ->
                    dng.writeImage(out, image)
                }
            }
            onCaptured(tmpFile, true)
        } catch (e: Exception) {
            Log.e(tag, "DngCreator failed", e)
            tmpFile.delete()
            onStatus("Could not write DNG: ${e.message}")
        } finally {
            image.close()
            onCaptureFinished()
        }
    }

    private fun closeCameraLocked() {
        runCatching { captureSession?.stopRepeating() }
        runCatching { captureSession?.close() }
        captureSession = null
        cameraDevice?.let { dev ->
            cameraDevice = null
            closingDevice = dev
            runCatching { dev.close() }
        }
        runCatching { rawReader?.close() }
        rawReader = null
        runCatching { jpegReader?.close() }
        jpegReader = null
        runCatching { previewSurface?.release() }
        previewSurface = null
        pendingImages.values.forEach { runCatching { it.close() } }
        pendingImages.clear()
        pendingResults.clear()
    }
}
