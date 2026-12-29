package studio.filmcomputer.android.camera

import android.graphics.SurfaceTexture
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.util.Log
import studio.filmcomputer.android.core.Finish
import studio.filmcomputer.android.core.ShaderLuts
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.min
import kotlin.math.sqrt

/**
 * OpenGL ES 3.0 live viewfinder renderer executing the exact Film Computer
 * spectral simulation pipeline (linear halation -> exposeFilm -> developFilm
 * -> density-space film grain -> finishPrint) directly on the Camera2 SurfaceTexture.
 */
class SpectralGlRenderer(
    private val onSurfaceTextureReady: (SurfaceTexture) -> Unit,
    private val onRequestRender: () -> Unit,
) : GLSurfaceView.Renderer {

    private val tag = "SpectralGlRenderer"
    private val pendingLuts = AtomicReference<ShaderLuts?>(null)
    private val lutsDirty = AtomicBoolean(false)
    private val frameAvailable = AtomicBoolean(false)

    private var surfaceTexture: SurfaceTexture? = null
    private var oesTexId = 0
    private var tableTexId = 0
    private var prevTableTexId = 0
    private var filmCurveTexId = 0
    private var printerTexId = 0
    private var paperCurveTexId = 0
    private var viewTexId = 0
    private var invTonemapTexId = 0
    private var programId = 0

    // Live Camera2 -> LibRaw per-frame color & tonemap calibration ring buffer (timestamp-matched)
    private val calLock = Any()
    private val calRing = arrayOfNulls<FrameColorCalibration>(16)
    private var calWriteIdx = 0
    private var latestCal: FrameColorCalibration? = null
    private var activeCamToRec = ViewfinderCalibration.DEFAULT_SRGB_TO_REC2020.copyOf()
    private var hasInitializedCamToRec = false
    private var activeInvTonemap: FloatArray? = null
    private var useInvTonemap = false
    @Volatile
    private var daylightGateEnabled = false

    @Volatile
    private var wipeStartNs = 0L
    @Volatile
    private var wipeTint = floatArrayOf(1f, 0.94f, 0.85f)
    private var lastUploadedTable: FloatArray? = null
    private var wipePendingCopy = AtomicBoolean(false)

    private var viewWidth = 1
    private var viewHeight = 1
    @Volatile
    private var geometry = ViewfinderGeometry(1440, 1080, 90, 0)

    @Volatile
    private var liveFxEnabled = true
    @Volatile
    private var finishGrain = 1.0f
    @Volatile
    private var finishHalation = 1.0f
    @Volatile
    private var finishGateMm = 36.0f
    private var frameCounter = 0

    private var currentNeutral = true
    private var currentPaper = false
    private var currentGrid = 49
    private var currentStrength = 0f
    private var currentPaperEV = 0f
    private var currentShift = floatArrayOf(0f, 0f, 0f)
    private var currentFinv = floatArrayOf(1f, 1f, 1f)
    private var currentPinv = floatArrayOf(1f, 1f, 1f)
    private var currentMatrix = floatArrayOf(1f,0f,0f, 0f,1f,0f, 0f,0f,1f)
    private var currentNeutralGain = floatArrayOf(1f, 1f, 1f)
    private var currentScreen = DEFAULT_REC_TO_SCREEN.copyOf()
    private var currentOpticRms = 0f
    private var currentOpticCorr = 0.35f
    private var currentOpticGrainUm = 8f
    private var currentHalationRgb = floatArrayOf(0f, 0f, 0f)
    private var currentSpectralHalation = false
    private var currentUseAsymDir = false
    private var currentDirK = FloatArray(9)

    private val stMatrix = FloatArray(16)
    private val quadBuf: FloatBuffer = ByteBuffer.allocateDirect(4 * 4 * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .put(floatArrayOf(
            -1f, -1f, 0f, 0f,
             1f, -1f, 1f, 0f,
            -1f,  1f, 0f, 1f,
             1f,  1f, 1f, 1f,
        )).apply { position(0) }

    fun setLuts(luts: ShaderLuts?) {
        if (luts == null) return
        pendingLuts.set(luts)
        lutsDirty.set(true)
        onRequestRender()
    }

    fun triggerFilterWipe(rgbHex: Int?) {
        wipeTint = if (rgbHex != null) {
            floatArrayOf(
                ((rgbHex shr 16) and 0xFF) / 255f,
                ((rgbHex shr 8) and 0xFF) / 255f,
                (rgbHex and 0xFF) / 255f,
            )
        } else floatArrayOf(1f, 1f, 1f)
        wipePendingCopy.set(true)
        wipeStartNs = System.nanoTime()
        onRequestRender()
    }

    fun setLiveEffects(enabled: Boolean, finish: Finish) {
        liveFxEnabled = enabled
        finishGrain = finish.grain.toFloat().coerceIn(0f, 2f)
        finishHalation = finish.halation.toFloat().coerceIn(0f, 2f)
        finishGateMm = finish.gateMm.toFloat().coerceIn(8f, 200f)
        onRequestRender()
    }

    internal fun setPreviewGeometry(geometry: ViewfinderGeometry) {
        this.geometry = geometry
        onRequestRender()
    }

    fun setDaylightGate(enabled: Boolean) {
        if (daylightGateEnabled != enabled) {
            daylightGateEnabled = enabled
            synchronized(calLock) {
                hasInitializedCamToRec = false
            }
            onRequestRender()
        }
    }

    fun resetCalibration() {
        synchronized(calLock) {
            calRing.fill(null)
            calWriteIdx = 0
            latestCal = null
            System.arraycopy(ViewfinderCalibration.DEFAULT_SRGB_TO_REC2020, 0, activeCamToRec, 0, 9)
            hasInitializedCamToRec = false
            activeInvTonemap = null
            useInvTonemap = false
        }
        onRequestRender()
    }

    fun submitFrameCalibration(cal: FrameColorCalibration) {
        synchronized(calLock) {
            calRing[calWriteIdx] = cal
            calWriteIdx = (calWriteIdx + 1) % calRing.size
            latestCal = cal
        }
    }

    private fun resolveCalibrationForFrame(frameTimestampNs: Long): Pair<FrameColorCalibration?, Boolean> {
        synchronized(calLock) {
            if (frameTimestampNs != 0L) {
                for (i in calRing.indices) {
                    val entry = calRing[i]
                    if (entry != null && entry.timestampNs == frameTimestampNs) {
                        return entry to true
                    }
                }
            }
            return latestCal to false
        }
    }

    fun getSurfaceTexture(): SurfaceTexture? = surfaceTexture

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES30.glClearColor(0f, 0f, 0f, 1f)
        programId = compileProgram(VERTEX_SHADER, FRAGMENT_SHADER)

        val tex = IntArray(8)
        GLES30.glGenTextures(8, tex, 0)
        oesTexId = tex[0]
        tableTexId = tex[1]
        filmCurveTexId = tex[2]
        printerTexId = tex[3]
        paperCurveTexId = tex[4]
        viewTexId = tex[5]
        prevTableTexId = tex[6]
        invTonemapTexId = tex[7]

        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexId)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)

        uploadDummy2D(tableTexId, 2, 2, GLES30.GL_RGBA32F, GLES30.GL_RGBA, FloatArray(16))
        uploadDummy2D(prevTableTexId, 2, 2, GLES30.GL_RGBA32F, GLES30.GL_RGBA, FloatArray(16))
        uploadDummy2D(filmCurveTexId, 2, 3, GLES30.GL_R32F, GLES30.GL_RED, FloatArray(6))
        uploadDummy2D(paperCurveTexId, 2, 3, GLES30.GL_R32F, GLES30.GL_RED, FloatArray(6))
        uploadDummy2D(invTonemapTexId, ViewfinderCalibration.INV_TONEMAP_SAMPLES, 3, GLES30.GL_R32F, GLES30.GL_RED, FloatArray(ViewfinderCalibration.INV_TONEMAP_SAMPLES * 3))
        uploadDummy3D(printerTexId, 2, 2, 2, FloatArray(32))
        uploadDummy3D(viewTexId, 2, 2, 2, FloatArray(32))
        // Force fresh texture uploads after EGL context creation/recreation
        lastUploadedTable = null
        activeInvTonemap = null
        useInvTonemap = false

        val st = SurfaceTexture(oesTexId)
        st.setOnFrameAvailableListener {
            frameAvailable.set(true)
            onRequestRender()
        }
        surfaceTexture = st
        lutsDirty.set(true)
        onSurfaceTextureReady(st)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        viewWidth = width.coerceAtLeast(1)
        viewHeight = height.coerceAtLeast(1)
        GLES30.glViewport(0, 0, viewWidth, viewHeight)
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        val st = surfaceTexture ?: return
        if (frameAvailable.compareAndSet(true, false)) {
            runCatching { st.updateTexImage() }
            st.getTransformMatrix(stMatrix)
            frameCounter = (frameCounter + 1) and 0x3FFF
        }
        if (lutsDirty.compareAndSet(true, false)) {
            pendingLuts.get()?.let { uploadLuts(it) }
        }
        if (programId == 0) return

        // Update live per-frame Camera2 -> LibRaw Rec.2020 calibration matrix + inverse tonemap
        val (frameCal, exactTsMatch) = resolveCalibrationForFrame(st.timestamp)
        if (frameCal != null) {
            val targetMat = if (daylightGateEnabled) frameCal.daylightRec2020 else frameCal.camWbRec2020
            if (exactTsMatch || !hasInitializedCamToRec) {
                System.arraycopy(targetMat, 0, activeCamToRec, 0, 9)
                hasInitializedCamToRec = true
            } else {
                val alpha = 0.28f
                for (i in 0..8) {
                    activeCamToRec[i] += (targetMat[i] - activeCamToRec[i]) * alpha
                }
            }
            val nextInv = frameCal.invTonemap
            if (nextInv == null) {
                useInvTonemap = false
                activeInvTonemap = null
            } else {
                useInvTonemap = true
                if (tonemapChanged(activeInvTonemap, nextInv)) {
                    uploadDummy2D(
                        invTonemapTexId,
                        ViewfinderCalibration.INV_TONEMAP_SAMPLES,
                        3,
                        GLES30.GL_R32F,
                        GLES30.GL_RED,
                        nextInv,
                    )
                    activeInvTonemap = nextInv
                }
            }
        }

        val preview = geometry
        val viewport = preview.viewport(viewWidth, viewHeight)
        GLES30.glViewport(viewport.x, viewHeight - viewport.y - viewport.h, viewport.w, viewport.h)

        GLES30.glUseProgram(programId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uDisplayDegrees"), preview.displayDegrees)
        GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(programId, "uStMatrix"), 1, false, stMatrix, 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uNeutral"), if (currentNeutral) 1 else 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uPaper"), if (currentPaper) 1 else 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uGrid"), currentGrid)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uStrength"), currentStrength)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uUseAsymDir"), if (currentUseAsymDir) 1 else 0)
        GLES30.glUniform1fv(GLES30.glGetUniformLocation(programId, "uDirK"), 9, currentDirK, 0)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uPaperEV"), currentPaperEV)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uShift"), 1, currentShift, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uFinv"), 1, currentFinv, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uPinv"), 1, currentPinv, 0)
        GLES30.glUniform1fv(GLES30.glGetUniformLocation(programId, "uMatrix"), 9, currentMatrix, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uNeutralGain"), 1, currentNeutralGain, 0)
        GLES30.glUniform1fv(GLES30.glGetUniformLocation(programId, "uScreen"), 9, currentScreen, 0)
        GLES30.glUniform3f(GLES30.glGetUniformLocation(programId, "uCamToRecR"), activeCamToRec[0], activeCamToRec[1], activeCamToRec[2])
        GLES30.glUniform3f(GLES30.glGetUniformLocation(programId, "uCamToRecG"), activeCamToRec[3], activeCamToRec[4], activeCamToRec[5])
        GLES30.glUniform3f(GLES30.glGetUniformLocation(programId, "uCamToRecB"), activeCamToRec[6], activeCamToRec[7], activeCamToRec[8])
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uDaylightGate"), if (daylightGateEnabled) 1 else 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uUseInvTonemap"), if (useInvTonemap) 1 else 0)

        // Live optical grain + halation uniforms (scaled to the physical gate and calibrated stock optics)
        val fxOn = liveFxEnabled && !currentNeutral
        val gateScale = sqrt(36.0f / finishGateMm.coerceAtLeast(8.0f))
        val grainStrength = if (fxOn && finishGrain > 0.001f) {
            (currentOpticRms * finishGrain * gateScale * 0.55f).coerceIn(0f, 0.35f)
        } else 0f
        val grainPixelScale = (finishGateMm / 36.0f).coerceIn(0.45f, 3.0f)
        val corr = currentOpticCorr.coerceIn(0f, 1f)
        val grainShare = sqrt(corr)
        val grainResid = sqrt(1f - corr)

        val halScale = if (fxOn && finishHalation > 0.001f) finishHalation else 0f
        // Use exact calibrated physical halation return ratios from the stock .fcp:
        // CineStill 800T: [0.323, 0.034, 0.0] (red/green backing return); normal stocks: optic.energy.
        val halRgb = if (halScale > 0f) {
            floatArrayOf(
                (currentHalationRgb[0] * halScale).coerceIn(0f, 1.5f),
                (currentHalationRgb[1] * halScale).coerceIn(0f, 1.0f),
                (currentHalationRgb[2] * halScale).coerceIn(0f, 0.8f),
            )
        } else floatArrayOf(0f, 0f, 0f)
        val halBaseR = 0.014f * (36.0f / finishGateMm.coerceAtLeast(16.0f)).coerceIn(0.30f, 2.0f)
        val uvAspect = (preview.width.toFloat() / preview.height.toFloat()).coerceIn(0.5f, 2.5f)
        val halStepX = halBaseR / uvAspect
        val halStepY = halBaseR

        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uGrainAmt"), grainStrength)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uGrainScale"), grainPixelScale)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uGrainShare"), grainShare)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uGrainResid"), grainResid)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uFrameSeed"), (frameCounter % 64).toFloat() * 0.173f)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uHalRgb"), 1, halRgb, 0)
        GLES30.glUniform2f(GLES30.glGetUniformLocation(programId, "uHalStep"), halStepX, halStepY)

        // Optical glass reveal wipe progress (450 ms angled smoothstep across live video)
        val wipeElapsedMs = if (wipeStartNs > 0L) (System.nanoTime() - wipeStartNs) / 1_000_000f else 9999f
        val wipeT = if (wipeElapsedMs < 460f && !currentNeutral) (wipeElapsedMs / 450f).coerceIn(0f, 1f) else 1f
        GLES30.glUniform1f(GLES30.glGetUniformLocation(programId, "uWipeT"), wipeT)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(programId, "uWipeTint"), 1, wipeTint, 0)
        if (wipeT < 1f) onRequestRender()

        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uCamera"), 0)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE1)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tableTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uTable"), 1)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE6)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, prevTableTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uPrevTable"), 6)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE2)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, filmCurveTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uFilmCurve"), 2)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE3)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_3D, printerTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uPrinter"), 3)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE4)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, paperCurveTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uPaperCurve"), 4)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE5)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_3D, viewTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uView"), 5)

        GLES30.glActiveTexture(GLES30.GL_TEXTURE7)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, invTonemapTexId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(programId, "uInvTonemap"), 7)

        val aPos = GLES30.glGetAttribLocation(programId, "aPos")
        val aUv = GLES30.glGetAttribLocation(programId, "aUv")
        GLES30.glEnableVertexAttribArray(aPos)
        GLES30.glEnableVertexAttribArray(aUv)
        quadBuf.position(0)
        GLES30.glVertexAttribPointer(aPos, 2, GLES30.GL_FLOAT, false, 16, quadBuf)
        quadBuf.position(2)
        GLES30.glVertexAttribPointer(aUv, 2, GLES30.GL_FLOAT, false, 16, quadBuf)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        GLES30.glDisableVertexAttribArray(aPos)
        GLES30.glDisableVertexAttribArray(aUv)
    }

    private fun uploadLuts(luts: ShaderLuts) {
        currentNeutral = luts.neutral
        currentPaper = luts.paper
        currentGrid = luts.grid
        currentStrength = luts.strength
        currentPaperEV = luts.paperEV
        currentShift = luts.shift
        currentFinv = luts.finv
        currentPinv = luts.pinv
        currentMatrix = luts.matrix
        currentNeutralGain = luts.neutralGain
        currentOpticRms = luts.opticRms
        currentOpticCorr = luts.opticCorrelation
        currentOpticGrainUm = luts.opticGrainUm
        currentHalationRgb = luts.halationRgb
        currentSpectralHalation = luts.hasSpectralHalation
        currentUseAsymDir = luts.useAsymDir
        currentDirK = if (luts.dirK.size == 9) luts.dirK else FloatArray(9)
        luts.screen?.let { currentScreen = it }

        if (luts.neutral) return
        luts.table?.let {
            if (it.size >= 38 * 38 * 4) {
                val prev = lastUploadedTable
                if (wipePendingCopy.compareAndSet(true, false) && prev != null && prev.size >= 38 * 38 * 4) {
                    uploadDummy2D(prevTableTexId, 38, 38, GLES30.GL_RGBA32F, GLES30.GL_RGBA, prev)
                } else if (prev == null) {
                    uploadDummy2D(prevTableTexId, 38, 38, GLES30.GL_RGBA32F, GLES30.GL_RGBA, it)
                }
                uploadDummy2D(tableTexId, 38, 38, GLES30.GL_RGBA32F, GLES30.GL_RGBA, it)
                lastUploadedTable = it
            }
        }
        luts.filmCurve?.let {
            val ds = downsampleCurve(it)
            uploadDummy2D(filmCurveTexId, CURVE_SAMPLES, 3, GLES30.GL_R32F, GLES30.GL_RED, ds)
        }
        if (luts.paper) {
            luts.printer?.let {
                if (it.size >= 33 * 33 * 33 * 4) uploadDummy3D(printerTexId, 33, 33, 33, it)
            }
            luts.paperCurve?.let {
                val ds = downsampleCurve(it)
                uploadDummy2D(paperCurveTexId, CURVE_SAMPLES, 3, GLES30.GL_R32F, GLES30.GL_RED, ds)
            }
        }
        luts.view?.let {
            val g = luts.grid
            if (it.size >= g * g * g * 4) uploadDummy3D(viewTexId, g, g, g, it)
        }
    }

    private fun tonemapChanged(prev: FloatArray?, next: FloatArray): Boolean {
        if (prev == null || prev.size != next.size) return true
        // Sample sparsely across all 3 channels to avoid needless GL uploads when curve is stable
        var i = 0
        while (i < next.size) {
            if (kotlin.math.abs(prev[i] - next[i]) > 0.002f) return true
            i += 8
        }
        return false
    }

    private fun downsampleCurve(src: FloatArray): FloatArray {
        val dst = FloatArray(CURVE_SAMPLES * 3)
        val srcStride = 16385
        for (c in 0..2) {
            val base = c * srcStride
            val outBase = c * CURVE_SAMPLES
            for (i in 0 until CURVE_SAMPLES) {
                val idx = min(srcStride - 1, (i * 16384L / (CURVE_SAMPLES - 1)).toInt())
                dst[outBase + i] = src[base + idx]
            }
        }
        return dst
    }

    private fun uploadDummy2D(id: Int, w: Int, h: Int, internalFmt: Int, fmt: Int, data: FloatArray) {
        val buf = ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(data).apply { position(0) }
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, id)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D, 0, internalFmt, w, h, 0, fmt, GLES30.GL_FLOAT, buf)
    }

    private fun uploadDummy3D(id: Int, w: Int, h: Int, d: Int, data: FloatArray) {
        val buf = ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(data).apply { position(0) }
        GLES30.glBindTexture(GLES30.GL_TEXTURE_3D, id)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_3D, GLES30.GL_TEXTURE_WRAP_R, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexImage3D(GLES30.GL_TEXTURE_3D, 0, GLES30.GL_RGBA32F, w, h, d, 0, GLES30.GL_RGBA, GLES30.GL_FLOAT, buf)
    }

    private fun compileProgram(vs: String, fs: String): Int {
        fun shader(type: Int, src: String): Int {
            val s = GLES30.glCreateShader(type)
            GLES30.glShaderSource(s, src)
            GLES30.glCompileShader(s)
            val status = IntArray(1)
            GLES30.glGetShaderiv(s, GLES30.GL_COMPILE_STATUS, status, 0)
            if (status[0] == 0) {
                Log.e(tag, "Shader compile error: ${GLES30.glGetShaderInfoLog(s)}")
                GLES30.glDeleteShader(s)
                return 0
            }
            return s
        }
        val v = shader(GLES30.GL_VERTEX_SHADER, vs)
        val f = shader(GLES30.GL_FRAGMENT_SHADER, fs)
        if (v == 0 || f == 0) return 0
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, v)
        GLES30.glAttachShader(p, f)
        GLES30.glLinkProgram(p)
        val status = IntArray(1)
        GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, status, 0)
        if (status[0] == 0) {
            Log.e(tag, "Program link error: ${GLES30.glGetProgramInfoLog(p)}")
            GLES30.glDeleteProgram(p)
            return 0
        }
        GLES30.glDeleteShader(v)
        GLES30.glDeleteShader(f)
        return p
    }

    fun release() {
        surfaceTexture?.release()
        surfaceTexture = null
    }

    companion object {
        private const val CURVE_SAMPLES = 2049

        // Column-packed REC_TO_SCREEN matching spectra.py:
        // REC_TO_SCREEN = (inv(SRGB_TO_XYZ) @ RGB_TO_XYZ).T
        // Used by displayMap(): rgb = x*mat[0..2] + y*mat[3..5] + z*mat[6..8]
        internal val DEFAULT_REC_TO_SCREEN = floatArrayOf(
            1.660491f, -0.124550f, -0.018151f,
            -0.587641f, 1.132900f, -0.100579f,
            -0.072850f, -0.008349f, 1.118730f,
        )

        private val VERTEX_SHADER = """
            #version 300 es
            in vec2 aPos;
            in vec2 aUv;
            uniform mat4 uStMatrix;
            uniform int uDisplayDegrees;
            out vec2 vUv;
            out vec2 vScreenUv;
            void main() {
                gl_Position = vec4(aPos, 0.0, 1.0);
                // Camera2 already supplies sensor orientation in the SurfaceTexture transform.
                // Undo the display turn in bottom-left GL coordinates before sampling it.
                vec2 uv = aUv;
                if (uDisplayDegrees == 90) uv = vec2(aUv.y, 1.0 - aUv.x);
                else if (uDisplayDegrees == 180) uv = 1.0 - aUv;
                else if (uDisplayDegrees == 270) uv = vec2(1.0 - aUv.y, aUv.x);
                vUv = (uStMatrix * vec4(uv, 0.0, 1.0)).xy;
                vScreenUv = aUv;
            }
        """.trimIndent()

        private val FRAGMENT_SHADER = """
            #version 300 es
            #extension GL_OES_EGL_image_external_essl3 : require
            precision highp float;
            precision highp sampler2D;
            precision highp sampler3D;

            in vec2 vUv;
            in vec2 vScreenUv;
            out vec4 fragColor;

            uniform samplerExternalOES uCamera;
            uniform sampler2D uTable;
            uniform sampler2D uPrevTable;
            uniform sampler2D uFilmCurve;
            uniform sampler3D uPrinter;
            uniform sampler2D uPaperCurve;
            uniform sampler3D uView;
            uniform sampler2D uInvTonemap;

            uniform int uNeutral;
            uniform int uPaper;
            uniform int uGrid;
            uniform float uStrength;
            uniform int uUseAsymDir;
            uniform float uDirK[9];
            uniform float uPaperEV;
            uniform vec3 uShift;
            uniform vec3 uFinv;
            uniform vec3 uPinv;
            uniform float uMatrix[9];
            uniform vec3 uNeutralGain;
            uniform float uScreen[9];
            uniform vec3 uCamToRecR;
            uniform vec3 uCamToRecG;
            uniform vec3 uCamToRecB;
            uniform int uDaylightGate;
            uniform int uUseInvTonemap;

            uniform float uGrainAmt;
            uniform float uGrainScale;
            uniform float uGrainShare;
            uniform float uGrainResid;
            uniform float uFrameSeed;
            uniform vec3 uHalRgb;
            uniform vec2 uHalStep;
            uniform float uWipeT;
            uniform vec3 uWipeTint;

            vec3 srgbToLin(vec3 c) {
                c = clamp(c, 0.0, 1.0);
                bvec3 lo = lessThanEqual(c, vec3(0.04045));
                return mix(pow(max((c + 0.055) / 1.055, vec3(1e-7)), vec3(2.4)), c / 12.92, lo);
            }

            vec3 linToSrgb(vec3 c) {
                c = clamp(c, 0.0, 1.0);
                bvec3 lo = lessThanEqual(c, vec3(0.0031308));
                return mix(1.055 * pow(max(c, vec3(1e-7)), vec3(1.0 / 2.4)) - 0.055, 12.92 * c, lo);
            }

            float sampleInvTonemap(float y, int c) {
                float q = clamp(y, 0.0, 1.0) * ${ViewfinderCalibration.INV_TONEMAP_SAMPLES - 1}.0;
                int i = min(int(q), ${ViewfinderCalibration.INV_TONEMAP_SAMPLES - 2});
                float f = q - float(i);
                float v0 = texelFetch(uInvTonemap, ivec2(i, c), 0).r;
                float v1 = texelFetch(uInvTonemap, ivec2(i + 1, c), 0).r;
                return v0 + (v1 - v0) * f;
            }

            vec3 linearizeCam(vec3 cam) {
                if (uUseInvTonemap != 0) {
                    return vec3(
                        sampleInvTonemap(cam.r, 0),
                        sampleInvTonemap(cam.g, 1),
                        sampleInvTonemap(cam.b, 2)
                    );
                }
                return srgbToLin(cam);
            }

            vec3 camToRec2020(vec2 uv) {
                // Linearize using exact sRGB OETF (when TONEMAP_PRESET_CURVE_SRGB is active)
                // or inverted ISP TonemapCurve, then map directly into LibRaw's Rec.2020 space
                // via the per-frame calibrated matrix (canceling ISP AWB/CCM drift and applying
                // daylight-gate decoding for CineStill 800T / One-light).
                vec3 cam = clamp(texture(uCamera, clamp(uv, vec2(0.001), vec2(0.999))).rgb, 0.0, 1.0);
                vec3 lin = linearizeCam(cam);
                vec3 rec = max(vec3(
                    dot(uCamToRecR, lin),
                    dot(uCamToRecG, lin),
                    dot(uCamToRecB, lin)
                ), vec3(0.0));
                // Match LibRaw HighlightMode.Blend for hard-clipped white in 8-bit preview
                // so clipped specular highlights do not tint under camera-WB correction.
                if (uDaylightGate == 0) {
                    float satMin = min(cam.r, min(cam.g, cam.b));
                    if (satMin > 0.96) {
                        float y = dot(rec, vec3(0.262700212, 0.6779980715, 0.0593017165));
                        rec = mix(rec, vec3(y), smoothstep(0.96, 1.0, satMin));
                    }
                }
                return rec;
            }

            // Fast 4-channel hash for density-space film grain
            vec4 hash4(vec2 p) {
                vec4 p4 = fract(vec4(p.xyxy) * vec4(0.1031, 0.1030, 0.0973, 0.1099));
                p4 += dot(p4, p4.wzxy + 33.33);
                return fract((p4.xxyz + p4.yzzw) * p4.zywx);
            }

            vec3 filmGrainNoise(vec2 fragCoord) {
                vec2 cell = floor(fragCoord / max(1.0, 1.6 / uGrainScale));
                vec4 u = clamp(hash4(cell + vec2(uFrameSeed * 19.3, uFrameSeed * 7.1)), vec4(1e-4), vec4(0.9999));
                float r1 = sqrt(-2.0 * log(u.x)), t1 = 6.2831853 * u.y;
                float r2 = sqrt(-2.0 * log(u.z)), t2 = 6.2831853 * u.w;
                vec4 g = vec4(r1 * cos(t1), r1 * sin(t1), r2 * cos(t2), r2 * sin(t2));
                return g.w * uGrainShare + g.xyz * uGrainResid;
            }

            vec3 displayMap(vec3 value, float mat[9]) {
                vec3 rgb = value.x * vec3(mat[0], mat[1], mat[2])
                         + value.y * vec3(mat[3], mat[4], mat[5])
                         + value.z * vec3(mat[6], mat[7], mat[8]);
                float y = clamp(dot(rgb, vec3(0.2126390059, 0.7151686788, 0.0721923154)), 0.0, 1.0);
                float hi = max(rgb.x, max(rgb.y, rgb.z));
                float lo = min(rgb.x, min(rgb.y, rgb.z));
                float edge = max((hi - y) / max(1.0 - y, 1e-12), (y - lo) / max(y, 1e-12));
                if (edge > 0.85) {
                    float x = edge - 0.85;
                    rgb = y + (rgb - y) * ((0.85 + 0.15 * x / (0.15 + x)) / edge);
                }
                return linToSrgb(rgb);
            }

            float sampleCurve(sampler2D tex, float x, int c) {
                float q = clamp((x + 3.0) * (1.0 / 7.0), 0.0, 1.0) * ${CURVE_SAMPLES - 1}.0;
                int i = min(int(q), ${CURVE_SAMPLES - 2});
                float f = q - float(i);
                float v0 = texelFetch(tex, ivec2(i, c), 0).r;
                float v1 = texelFetch(tex, ivec2(i + 1, c), 0).r;
                return v0 + (v1 - v0) * f;
            }

            vec3 developCurve(sampler2D tex, vec3 x) {
                return vec3(sampleCurve(tex, x.x, 0), sampleCurve(tex, x.y, 1), sampleCurve(tex, x.z, 2));
            }

            vec3 tri3D(sampler3D tex, int n, vec3 d) {
                vec3 pos = clamp(d, 0.0, 1.0) * float(n - 1);
                ivec3 cell = min(ivec3(pos), ivec3(n - 2));
                vec3 t = pos - vec3(cell);
                vec3 v00 = texelFetch(tex, ivec3(cell.z, cell.y, cell.x), 0).rgb;
                vec3 v01 = texelFetch(tex, ivec3(cell.z + 1, cell.y, cell.x), 0).rgb;
                vec3 v10 = texelFetch(tex, ivec3(cell.z, cell.y + 1, cell.x), 0).rgb;
                vec3 v11 = texelFetch(tex, ivec3(cell.z + 1, cell.y + 1, cell.x), 0).rgb;
                vec3 u00 = texelFetch(tex, ivec3(cell.z, cell.y, cell.x + 1), 0).rgb;
                vec3 u01 = texelFetch(tex, ivec3(cell.z + 1, cell.y, cell.x + 1), 0).rgb;
                vec3 u10 = texelFetch(tex, ivec3(cell.z, cell.y + 1, cell.x + 1), 0).rgb;
                vec3 u11 = texelFetch(tex, ivec3(cell.z + 1, cell.y + 1, cell.x + 1), 0).rgb;
                vec3 a = mix(mix(v00, v01, t.z), mix(v10, v11, t.z), t.y);
                vec3 b = mix(mix(u00, u01, t.z), mix(u10, u11, t.z), t.y);
                return mix(a, b, t.x);
            }

            vec3 exposeFromTable(sampler2D tbl, vec3 rec) {
                vec3 rgb = max(rec, vec3(0.0));
                float power = rgb.x + rgb.y + rgb.z;
                vec2 pos = rgb.xy * (36.0 / max(1e-30, power));
                ivec2 cell = min(ivec2(pos), ivec2(36));
                vec2 t = pos - vec2(cell);
                vec3 c = texelFetch(tbl, ivec2(cell.y, cell.x), 0).rgb;
                vec3 u = texelFetch(tbl, ivec2(cell.y, cell.x + 1), 0).rgb;
                vec3 v = texelFetch(tbl, ivec2(cell.y + 1, cell.x), 0).rgb;
                vec3 w = texelFetch(tbl, ivec2(cell.y + 1, cell.x + 1), 0).rgb;
                return (c + (u - c) * t.x + (v - c) * t.y - (w + c - u - v) * min(0.0, 1.0 - t.x - t.y)) * power;
            }

            void main() {
                vec3 rec = camToRec2020(vUv);

                if (uNeutral != 0) {
                    vec3 rgb = max(rec, vec3(0.0)) * uNeutralGain;
                    float y = dot(rgb, vec3(0.262700212, 0.6779980715, 0.0593017165));
                    float a = max(0.0, y - 0.18);
                    if (y > 0.18) rgb *= (0.18 + 0.82 * a / (0.82 + a)) / y;
                    fragColor = vec4(displayMap(rgb, uScreen), 1.0);
                    return;
                }

                // 1. exposeFilm (38x38 barycentric spectral exposure table + live glass-slide wipe)
                vec3 field = exposeFromTable(uTable, rec);

                float wipeGlint = 0.0;
                if (uWipeT < 0.999) {
                    vec3 prevField = exposeFromTable(uPrevTable, rec);
                    float edge = 1.4 * uWipeT * uWipeT * (3.0 - 2.0 * uWipeT) - 0.3;
                    float coord = vScreenUv.x + (vScreenUv.y - 0.5) * 0.14;
                    float mask = smoothstep(edge, edge + 0.18, coord);
                    field = mix(field, prevField, mask);
                    float dist = abs(coord - (edge + 0.09));
                    wipeGlint = exp(-dist * dist * 420.0) * 0.18 * (1.0 - uWipeT);
                }

                // 1b. Energy-conserving linear optical halation matching Render.cpp:
                //     field_out = (field + blur(field) * halRatios) / (1 + halRatios).
                //     Uniform bright areas cancel identically (zero global red cast);
                //     bright specular edges scatter authentic red-orange halation into adjacent shadows.
                if (uHalRgb.r + uHalRgb.g + uHalRgb.b > 0.001) {
                    const vec2 dirs[16] = vec2[16](
                        // Inner ring (4 taps @ 0.28r, wt 0.11 each = 0.44)
                        vec2(0.28, 0.0), vec2(-0.28, 0.0), vec2(0.0, 0.28), vec2(0.0, -0.28),
                        // Mid ring (6 taps @ 0.62r, wt 0.055 each = 0.33)
                        vec2(0.62, 0.0), vec2(-0.62, 0.0),
                        vec2(0.31, 0.537), vec2(-0.31, 0.537), vec2(0.31, -0.537), vec2(-0.31, -0.537),
                        // Outer ring (6 taps @ 1.10r offset 30deg, wt 0.018333 each = 0.11)
                        vec2(0.953, 0.55), vec2(-0.953, 0.55), vec2(0.953, -0.55), vec2(-0.953, -0.55),
                        vec2(0.0, 1.10), vec2(0.0, -1.10)
                    );
                    // Center weight 0.12 + 0.44 + 0.33 + 0.11 = 1.000 exact energy conservation
                    vec3 blurField = field * 0.12;
                    for (int k = 0; k < 16; k++) {
                        float wt = k < 4 ? 0.11 : (k < 10 ? 0.055 : 0.0183333);
                        vec3 nbRec = camToRec2020(vUv + dirs[k] * uHalStep);
                        blurField += exposeFromTable(uTable, nbRec) * wt;
                    }
                    field = (field + blurField * uHalRgb) / (vec3(1.0) + uHalRgb);
                }

                // 2. developFilm
                vec3 lx = log(max(field * (1.0 / 0.18), vec3(1e-12))) * 0.4342944819;
                vec3 d;
                if (uUseAsymDir != 0) {
                    vec3 h = lx + uShift;
                    float act0 = sampleCurve(uFilmCurve, h.x, 0);
                    float act1 = sampleCurve(uFilmCurve, h.y, 1);
                    float act2 = sampleCurve(uFilmCurve, h.z, 2);
                    float d0 = 0.0, d1 = 0.0, d2 = 0.0;
                    if (uDirK[1] != 0.0) d0 += uDirK[1] * (sampleCurve(uFilmCurve, h.x + (uShift.y - uShift.x), 1) - act1);
                    if (uDirK[2] != 0.0) d0 += uDirK[2] * (sampleCurve(uFilmCurve, h.x + (uShift.z - uShift.x), 2) - act2);
                    if (uDirK[3] != 0.0) d1 += uDirK[3] * (sampleCurve(uFilmCurve, h.y + (uShift.x - uShift.y), 0) - act0);
                    if (uDirK[5] != 0.0) d1 += uDirK[5] * (sampleCurve(uFilmCurve, h.y + (uShift.z - uShift.y), 2) - act2);
                    if (uDirK[6] != 0.0) d2 += uDirK[6] * (sampleCurve(uFilmCurve, h.z + (uShift.x - uShift.z), 0) - act0);
                    if (uDirK[7] != 0.0) d2 += uDirK[7] * (sampleCurve(uFilmCurve, h.z + (uShift.y - uShift.z), 1) - act1);
                    d = vec3(
                        sampleCurve(uFilmCurve, h.x + d0, 0),
                        sampleCurve(uFilmCurve, h.y + d1, 1),
                        sampleCurve(uFilmCurve, h.z + d2, 2)
                    );
                } else {
                    float avg = (lx.x + lx.y + lx.z) / 3.0;
                    vec3 h = lx + uShift + uStrength * 0.7 * tanh((lx - avg) / 0.7);
                    d = developCurve(uFilmCurve, h);
                }

                // 2b. Live film grain in density space (matches Preview.metal sqrt(4*v*(1-v)))
                if (uGrainAmt > 0.0001) {
                    vec3 vn = clamp(d * uFinv, 0.0, 1.0);
                    d += uGrainAmt * filmGrainNoise(gl_FragCoord.xy) * sqrt(max(vec3(0.0), 4.0 * vn * (1.0 - vn)));
                }

                // 3. finishPrint
                vec3 a = d * uFinv;
                if (uPaper != 0) {
                    a = developCurve(uPaperCurve, tri3D(uPrinter, 33, a) + uPaperEV) * uPinv;
                }
                vec3 linearOut = exp2(tri3D(uView, uGrid, a));
                vec3 disp = displayMap(linearOut, uMatrix);
                if (wipeGlint > 0.001) disp = clamp(disp + uWipeTint * wipeGlint, 0.0, 1.0);
                fragColor = vec4(disp, 1.0);
            }
        """.trimIndent()
    }
}
