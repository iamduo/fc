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

/**
 * Camera2 controller with support for:
 * - Physical lens switching (e.g. S24 Ultra 0.6x / 1x / 3x / 5x)
 * - Standard RAW_SENSOR (12 MP) and ULTRA_HIGH_RESOLUTION_SENSOR MAXIMUM_RESOLUTION RAW_SENSOR (50/200 MP)
 * - Automatic fallback to standard RAW if the OEM HAL rejects max-res + preview combination
 * - DNG creation via DngCreator paired by capture timestamp
 */
class SpectralCameraController(
    private val context: Context,
    private val onStatus: (String) -> Unit,
    private val onCaptureStarted: () -> Unit,
    private val onRawCaptured: (File, Boolean) -> Unit,
    private val onCaptureFinished: () -> Unit,
) {
    private val tag = "SpectralCameraCtrl"
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null
    private val sessionExecutor = Executors.newSingleThreadExecutor()

    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewSurface: Surface? = null
    private var surfaceTexture: SurfaceTexture? = null
    private var rawReader: ImageReader? = null
    private var jpegReader: ImageReader? = null
    private var characteristics: CameraCharacteristics? = null
    private var activeLens: CameraLensInfo? = null
    private var activeRawOption: RawSizeOption? = null
    private var aeCompIndex: Int = 0
    private var deviceRotationDegrees: Int = 0

    private val pendingImages = ConcurrentHashMap<Long, Image>()
    private val pendingResults = ConcurrentHashMap<Long, TotalCaptureResult>()
    private var pendingCaptureIsLandscape = false
    private var fallbackAttempted = false

    fun startThread() {
        if (bgThread != null) return
        bgThread = HandlerThread("SpectralCameraBg").also { it.start() }
        bgHandler = Handler(bgThread!!.looper)
    }

    fun stopThread() {
        closeCamera()
        bgThread?.quitSafely()
        runCatching { bgThread?.join(1000) }
        bgThread = null
        bgHandler = null
    }

    fun setSurfaceTexture(st: SurfaceTexture) {
        surfaceTexture = st
    }

    fun setDeviceRotation(degrees: Int) {
        deviceRotationDegrees = degrees
    }

    @SuppressLint("MissingPermission")
    fun open(lens: CameraLensInfo, rawOption: RawSizeOption?, forceFallback: Boolean = false) {
        startThread()
        val handler = bgHandler ?: return
        closeCamera()

        activeLens = lens
        activeRawOption = if (forceFallback) lens.defaultRaw else (rawOption ?: lens.defaultRaw)
        fallbackAttempted = forceFallback

        val st = surfaceTexture
        if (st == null) {
            Log.w(tag, "SurfaceTexture not ready yet; deferring open.")
            return
        }
        st.setDefaultBufferSize(lens.previewSize.width, lens.previewSize.height)
        previewSurface = Surface(st)

        characteristics = runCatching {
            cameraManager.getCameraCharacteristics(lens.physicalCameraId ?: lens.openCameraId)
        }.getOrNull()

        runCatching {
            cameraManager.openCamera(lens.openCameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    cameraDevice = camera
                    createSession(camera, lens, activeRawOption)
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    cameraDevice = null
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    cameraDevice = null
                    onStatus("Camera error ($error).")
                }
            }, handler)
        }.onFailure { e ->
            onStatus("Could not open camera: ${e.message}")
        }
    }

    private fun createSession(camera: CameraDevice, lens: CameraLensInfo, rawOpt: RawSizeOption?) {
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
            // Device without RAW_SENSOR capability (e.g. minimal emulator)
            val sz = lens.jpegSizes.firstOrNull() ?: lens.previewSize
            val reader = ImageReader.newInstance(sz.width, sz.height, ImageFormat.JPEG, 2)
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireNextImage() ?: return@setOnImageAvailableListener
                img.close()
                onStatus("This camera lens does not expose RAW_SENSOR via Camera2.")
                onCaptureFinished()
            }, handler)
            jpegReader = reader
            outputs.add(OutputConfiguration(reader.surface))
        }

        val config = SessionConfiguration(
            SessionConfiguration.SESSION_REGULAR,
            outputs,
            sessionExecutor,
            object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    captureSession = session
                    startRepeatingPreview()
                }

                override fun onConfigureFailed(session: CameraCaptureSession) {
                    Log.w(tag, "Session configure failed (maxRes=${rawOpt?.isMaxResolutionMode})")
                    if (rawOpt?.isMaxResolutionMode == true && !fallbackAttempted) {
                        onStatus("Device HAL rejected ${rawOpt.label} RAW stream alongside preview; switched to standard RAW.")
                        handler.post { open(lens, lens.defaultRaw, forceFallback = true) }
                    } else {
                        onStatus("Camera session configuration failed.")
                    }
                }
            },
        )
        runCatching { camera.createCaptureSession(config) }
            .onFailure { e -> onStatus("Session error: ${e.message}") }
    }

    private fun startRepeatingPreview() {
        val cam = cameraDevice ?: return
        val session = captureSession ?: return
        val pSurf = previewSurface ?: return
        val handler = bgHandler ?: return
        runCatching {
            val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(pSurf)
                set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
                set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, aeCompIndex)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    set(CaptureRequest.SENSOR_PIXEL_MODE, CameraMetadata.SENSOR_PIXEL_MODE_DEFAULT)
                }
            }
            session.setRepeatingRequest(req.build(), null, handler)
        }
    }

    fun setExposureCompensation(index: Int) {
        val lens = activeLens ?: return
        aeCompIndex = index.coerceIn(lens.aeCompRange.lower, lens.aeCompRange.upper)
        startRepeatingPreview()
    }

    fun tapToFocus(normX: Float, normY: Float) {
        val cam = cameraDevice ?: return
        val session = captureSession ?: return
        val pSurf = previewSurface ?: return
        val chars = characteristics ?: return
        val handler = bgHandler ?: return
        val activeArray = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: return

        val cx = (normY * activeArray.width()).toInt().coerceIn(0, activeArray.width() - 1)
        val cy = ((1f - normX) * activeArray.height()).toInt().coerceIn(0, activeArray.height() - 1)
        val halfW = (activeArray.width() * 0.08f).toInt().coerceAtLeast(32)
        val halfH = (activeArray.height() * 0.08f).toInt().coerceAtLeast(32)
        val rect = MeteringRectangle(
            (cx - halfW).coerceAtLeast(0),
            (cy - halfH).coerceAtLeast(0),
            (halfW * 2).coerceAtMost(activeArray.width()),
            (halfH * 2).coerceAtMost(activeArray.height()),
            MeteringRectangle.METERING_WEIGHT_MAX - 1,
        )

        runCatching {
            val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(pSurf)
                set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(rect))
                set(CaptureRequest.CONTROL_AE_REGIONS, arrayOf(rect))
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_AUTO)
                set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_START)
                set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, aeCompIndex)
            }
            session.capture(req.build(), null, handler)
        }
    }

    fun capture() {
        val cam = cameraDevice ?: return
        val session = captureSession ?: return
        val reader = rawReader
        val handler = bgHandler ?: return
        if (reader == null) {
            onStatus("RAW_SENSOR is not available on this lens.")
            return
        }

        val rawOpt = activeRawOption
        pendingCaptureIsLandscape = (deviceRotationDegrees == 90 || deviceRotationDegrees == 270)
        onCaptureStarted()

        runCatching {
            val req = cam.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                addTarget(reader.surface)
                set(CaptureRequest.CONTROL_CAPTURE_INTENT, CameraMetadata.CONTROL_CAPTURE_INTENT_STILL_CAPTURE)
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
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

    private fun writeDngAndNotify(image: Image, result: TotalCaptureResult) {
        val chars = characteristics
        if (chars == null) {
            image.close()
            onCaptureFinished()
            return
        }
        val tmpDir = File(context.cacheDir, "captures").apply { mkdirs() }
        val tmpFile = File(tmpDir, "cap_${System.currentTimeMillis()}.dng")
        try {
            val sensorOrient = activeLens?.sensorOrientation ?: 90
            val jpegOrient = (sensorOrient + deviceRotationDegrees + 360) % 360
            val exifOrient = when (jpegOrient) {
                90 -> ExifInterface.ORIENTATION_ROTATE_90
                180 -> ExifInterface.ORIENTATION_ROTATE_180
                270 -> ExifInterface.ORIENTATION_ROTATE_270
                else -> ExifInterface.ORIENTATION_NORMAL
            }
            DngCreator(chars, result).use { dng ->
                dng.setOrientation(exifOrient)
                FileOutputStream(tmpFile).use { out ->
                    dng.writeImage(out, image)
                }
            }
            onRawCaptured(tmpFile, pendingCaptureIsLandscape)
        } catch (e: Exception) {
            Log.e(tag, "DngCreator failed", e)
            tmpFile.delete()
            onStatus("Could not write DNG: ${e.message}")
        } finally {
            image.close()
            onCaptureFinished()
        }
    }

    fun closeCamera() {
        runCatching { captureSession?.close() }
        captureSession = null
        runCatching { cameraDevice?.close() }
        cameraDevice = null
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
