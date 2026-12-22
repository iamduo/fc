package studio.filmcomputer.android.core

import android.graphics.Bitmap
import java.io.Closeable

data class ShaderLuts(
    val neutral: Boolean,
    val paper: Boolean,
    val grid: Int,
    val strength: Float,
    val paperEV: Float,
    val shift: FloatArray,
    val finv: FloatArray,
    val pinv: FloatArray,
    val matrix: FloatArray,
    val neutralGain: FloatArray,
    val screen: FloatArray?,
    val table: FloatArray?,       // 38*38*4
    val filmCurve: FloatArray?,   // 3*16385
    val printer: FloatArray?,     // 33*33*33*4
    val paperCurve: FloatArray?,  // 3*16385
    val view: FloatArray?,        // grid^3*4
    val opticRms: Float = 0f,
    val opticCorrelation: Float = 0.35f,
    val opticGrainUm: Float = 8f,
    val halationRgb: FloatArray = floatArrayOf(0f, 0f, 0f),
    val hasSpectralHalation: Boolean = false,
)

class NativeRaster(val handle: Long, val width: Int, val height: Int) : Closeable {
    @Volatile
    private var closed = false

    val isClosed: Boolean get() = closed

    override fun close() {
        if (!closed && handle != 0L) {
            closed = true
            NativeEngine.nativeReleaseRaster(handle)
        }
    }
}

object NativeEngine {
    init {
        System.loadLibrary("filmcomputer_jni")
    }

    external fun nativeLoadStock(path: String, oneLight: Int): Long
    external fun nativeLoadStockTimed(path: String, sceneWB: DoubleArray): Long
    external fun nativeLoadStockTimedFrom(basePtr: Long, sceneWB: DoubleArray): Long
    external fun nativeCreateDraftFrom(
        basePtr: Long,
        path: String,
        changes: DoubleArray,
        outProfile: DoubleArray,
    ): Long
    external fun nativeCloseStock(ptr: Long)

    // outMeta: [errorCode, width, height, nativeWidth, nativeHeight, anchor]
    external fun nativeDecodeRaw(
        path: String,
        previewEdge: Int,
        daylightGate: Int,
        outMeta: DoubleArray,
        outSceneWB: DoubleArray,
    ): Long

    external fun nativeDecodeRawRegion(
        path: String,
        daylightGate: Int,
        cropX: Int,
        cropY: Int,
        cropW: Int,
        cropH: Int,
        cancelToken: Long,
        outMeta: DoubleArray,
        outSceneWB: DoubleArray,
    ): Long

    external fun nativeReadRawFraming(path: String): IntArray
    external fun nativeRawError(code: Int): String
    external fun nativeDecodeTiff(path: String, outDims: IntArray): Long
    external fun nativeCreateRasterFromBitmap(bitmap: Bitmap): Long
    external fun nativeScaleRaster(handle: Long, dstW: Int, dstH: Int): Long
    external fun nativeCropRaster(handle: Long, x: Int, y: Int, w: Int, h: Int): Long
    external fun nativeReleaseRaster(handle: Long)
    external fun nativeRasterWidth(handle: Long): Int
    external fun nativeRasterHeight(handle: Long): Int

    external fun nativeRenderToBitmap(
        stockPtr: Long,
        rasterHandle: Long,
        controls: DoubleArray,
        seed: Int,
        filter: Int,
        cropX: Int,
        cropY: Int,
        cropW: Int,
        cropH: Int,
        outBitmap: Bitmap,
    ): Boolean

    external fun nativeCreateLinearFromFloat(rgb: FloatArray, w: Int, h: Int): Long

    external fun nativeRenderToLinear(
        stockPtr: Long,
        rasterHandle: Long,
        controls: DoubleArray,
        seed: Int,
        filter: Int,
        cropX: Int,
        cropY: Int,
        cropW: Int,
        cropH: Int,
    ): Long

    external fun nativeLinearToBitmap(
        linearHandle: Long,
        outBitmap: Bitmap,
    ): Boolean

    external fun nativeEncodeLinearTileToP010(
        linearHandle: Long,
        tileX: Int,
        tileY: Int,
        tileW: Int,
        tileH: Int,
        fullRange: Boolean,
        yBuf: java.nio.ByteBuffer,
        yRowStride: Int,
        uBuf: java.nio.ByteBuffer,
        uRowStride: Int,
        uPixelStride: Int,
        vBuf: java.nio.ByteBuffer,
        vRowStride: Int,
        vPixelStride: Int,
    ): Boolean

    external fun nativeExport16Bit(
        outPath: String,
        isTiff: Boolean,
        stockPtr: Long,
        rasterHandle: Long,
        controls: DoubleArray,
        seed: Int,
        filter: Int,
        cropX: Int,
        cropY: Int,
        cropW: Int,
        cropH: Int,
    ): String?

    external fun nativeEncodeFaceInput(rasterHandle: Long): ByteArray?
    external fun nativeCreateScene(rasterHandle: Long, boxes: DoubleArray?, count: Int): Long
    external fun nativeCloseScene(ptr: Long)

    external fun nativeMeterScene(
        stockPtr: Long,
        scenePtr: Long,
        intent: String,
        locks: Int,
        manual: DoubleArray,
        limited: Int,
        outResult: DoubleArray,
    ): String?

    external fun nativePreviewGain(
        stockPtr: Long,
        gate: Double,
        sourceEdge: Int,
        displayEdge: Int,
    ): Double

    external fun nativeAvailableMemory(): Long
    external fun nativeZoomCancelBegin(): Long
    external fun nativeZoomCancel()

    external fun nativeSaveWorkingRaster(
        path: String,
        rasterHandle: Long,
        versionHash: Long,
        nw: Int,
        nh: Int,
        anchor: Double,
        sourceSize: Long,
        wb0: Double,
        wb1: Double,
        wb2: Double,
    ): Boolean

    external fun nativeLoadWorkingRaster(
        path: String,
        versionHash: Long,
        sourceSize: Long,
        outMeta: DoubleArray,
    ): Long

    external fun nativeExtractShaderLuts(
        stockPtr: Long,
        filmEv: Double,
        printEv: Double,
        warmth: Double,
        tint: Double,
        filter: Int,
    ): Array<Any?>?

    fun extractShaderLuts(
        stockPtr: Long,
        filmEv: Double,
        printEv: Double,
        warmth: Double,
        tint: Double,
        filter: Int,
    ): ShaderLuts? {
        val raw = nativeExtractShaderLuts(stockPtr, filmEv, printEv, warmth, tint, filter) ?: return null
        val p = raw[0] as? FloatArray ?: return null
        if (p.size < 33) return null
        return ShaderLuts(
            neutral = p[0] > 0.5f,
            paper = p[1] > 0.5f,
            grid = p[2].toInt(),
            strength = p[3],
            paperEV = p[4],
            shift = floatArrayOf(p[5], p[6], p[7]),
            finv = floatArrayOf(p[8], p[9], p[10]),
            pinv = floatArrayOf(p[11], p[12], p[13]),
            matrix = p.copyOfRange(14, 23),
            neutralGain = floatArrayOf(p[23], p[24], p[25]),
            screen = raw[6] as? FloatArray,
            table = raw[1] as? FloatArray,
            filmCurve = raw[2] as? FloatArray,
            printer = raw[3] as? FloatArray,
            paperCurve = raw[4] as? FloatArray,
            view = raw[5] as? FloatArray,
            opticRms = p[26],
            opticCorrelation = p[27],
            opticGrainUm = p[28],
            halationRgb = floatArrayOf(p[29], p[30], p[31]),
            hasSpectralHalation = p[32] > 0.5f,
        )
    }

    const val PAD_RAW_LIMIT = -200001
    const val PAD_RAW_CANCELLED = -200002
    const val PAD_RAW_MEMORY = -200003
}
