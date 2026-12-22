package studio.filmcomputer.android.core

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.max

/**
 * Encodes a linear sRGB float native raster directly to a true 10-bit SDR HEIC (HEVC Main10, P010)
 * using Android's hardware MediaCodec + MediaMuxer(MUXER_OUTPUT_HEIF).
 *
 * Uses 512x512 HEIF grid tiling so arbitrary resolutions (including 50 MP / 200 MP and XPan 65:24)
 * encode with < 1 MB tile working memory and work with CQ-mode hardware HEVC tile encoders
 * (e.g. c2.qti.hevc.encoder.cq on Snapdragon / Galaxy S24 Ultra).
 */
object Heic10BitEncoder {
    private const val TAG = "Heic10BitEncoder"
    private const val TILE_SIZE = 512
    private const val TIMEOUT_US = 25_000L
    private const val MAX_ENCODE_MS = 45_000L

    private data class Candidate(
        val name: String,
        val isHardware: Boolean,
        val supportsCq: Boolean,
        val minW: Int,
        val minH: Int,
        val maxW: Int,
        val maxH: Int,
        val alignW: Int,
        val alignH: Int,
    )

    @Volatile
    private var cachedSupported: Boolean? = null

    fun isSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        cachedSupported?.let { return it }
        val ok = runCatching { findCandidates().isNotEmpty() }.getOrDefault(false)
        cachedSupported = ok
        return ok
    }

    /**
     * Encodes [linearHandle] (width x height linear sRGB float buffer) to a 10-bit HEIC file at [dest].
     * Returns true if a valid 10-bit HEIC file was written, or false if unsupported/failed (caller
     * should fall back to 8-bit HeifWriter / JPEG).
     */
    fun encode(
        linearHandle: Long,
        width: Int,
        height: Int,
        dest: File,
        quality: Int = 96,
    ): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        if (linearHandle == 0L || width <= 0 || height <= 0) return false

        val candidates = runCatching { findCandidates() }.getOrDefault(emptyList())
        if (candidates.isEmpty()) return false

        for (cand in candidates) {
            dest.delete()
            val ok = runCatching {
                encodeWithCandidate(cand, linearHandle, width, height, dest, quality)
            }.getOrElse { e ->
                Log.w(TAG, "10-bit HEIC attempt failed on ${cand.name}: ${e.message}")
                dest.delete()
                false
            }
            if (ok && dest.exists() && dest.length() > 100) {
                Log.i(TAG, "Wrote 10-bit HEIC (${width}x${height}, ${dest.length()} B) via ${cand.name}")
                return true
            }
            dest.delete()
        }
        return false
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun findCandidates(): List<Candidate> {
        val list = MediaCodecList(MediaCodecList.ALL_CODECS)
        val found = mutableListOf<Candidate>()
        for (info in list.codecInfos) {
            if (!info.isEncoder) continue
            if (MediaFormat.MIMETYPE_VIDEO_HEVC !in info.supportedTypes) continue
            val caps = runCatching { info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_HEVC) }.getOrNull()
                ?: continue
            val hasP010 = MediaCodecInfo.CodecCapabilities.COLOR_FormatYUVP010 in caps.colorFormats
            val hasMain10 = caps.profileLevels.any {
                it.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10
            }
            if (!hasP010 || !hasMain10) continue

            val vCaps = caps.videoCapabilities ?: continue
            val widths = vCaps.supportedWidths
            val heights = vCaps.supportedHeights
            if (!widths.contains(TILE_SIZE) || !heights.contains(TILE_SIZE)) continue

            val supportsCq = caps.encoderCapabilities?.isBitrateModeSupported(
                MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CQ
            ) == true
            val isHw = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isHardwareAccelerated
            } else {
                !info.name.startsWith("c2.android.", ignoreCase = true) &&
                    !info.name.startsWith("OMX.google.", ignoreCase = true)
            }
            found += Candidate(
                name = info.name,
                isHardware = isHw,
                supportsCq = supportsCq,
                minW = widths.lower,
                minH = heights.lower,
                maxW = widths.upper,
                maxH = heights.upper,
                alignW = max(2, vCaps.widthAlignment),
                alignH = max(2, vCaps.heightAlignment),
            )
        }
        return found.sortedWith(
            compareByDescending<Candidate> { it.isHardware }
                .thenByDescending { it.supportsCq }
                .thenBy { it.name.contains(".hdr", ignoreCase = true) }
        )
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun encodeWithCandidate(
        cand: Candidate,
        linearHandle: Long,
        width: Int,
        height: Int,
        dest: File,
        quality: Int,
    ): Boolean {
        val useSingleFrame = width <= TILE_SIZE && height <= TILE_SIZE &&
            width >= cand.minW && height >= cand.minH &&
            width % cand.alignW == 0 && height % cand.alignH == 0
        val useGrid = !useSingleFrame
        val tileW = if (useGrid) TILE_SIZE else width
        val tileH = if (useGrid) TILE_SIZE else height
        val gridCols = if (useGrid) (width + tileW - 1) / tileW else 1
        val gridRows = if (useGrid) (height + tileH - 1) / tileH else 1
        val totalTiles = gridRows * gridCols

        val encFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_HEVC, tileW, tileH).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUVP010)
            setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10)
            setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
            setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
            setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_FULL)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 0)
            setInteger(MediaFormat.KEY_FRAME_RATE, 1)
            if (cand.supportsCq) {
                setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CQ)
                setInteger(MediaFormat.KEY_QUALITY, quality.coerceIn(0, 100))
            } else {
                setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR)
                val bpp = 8.0 * (quality.coerceIn(50, 100) / 100.0)
                val bitrate = (tileW.toLong() * tileH.toLong() * bpp).toInt().coerceIn(4_000_000, 40_000_000)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            }
        }

        var codec: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            codec = MediaCodec.createByCodecName(cand.name)
            codec.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()

            val inFmt = codec.inputFormat
            val negotiatedRange = optInt(inFmt, MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_FULL)
            val useFullRange = negotiatedRange != MediaFormat.COLOR_RANGE_LIMITED
            val inSliceH = max(tileH, optInt(inFmt, MediaFormat.KEY_SLICE_HEIGHT, tileH))
            val inStrideRaw = optInt(inFmt, MediaFormat.KEY_STRIDE, tileW * 2)
            // MediaFormat KEY_STRIDE for P010 may be reported in bytes (>= tileW*2) or pixels (== tileW)
            val inStrideBytes = if (inStrideRaw >= tileW * 2) inStrideRaw else inStrideRaw * 2

            muxer = MediaMuxer(dest.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_HEIF)
            var trackIndex = -1
            val bufInfo = MediaCodec.BufferInfo()

            var nextTile = 0
            var inputEosSent = false
            var outputTiles = 0
            var outputEos = false
            val deadlineMs = System.currentTimeMillis() + MAX_ENCODE_MS

            while (!outputEos && outputTiles < totalTiles) {
                if (System.currentTimeMillis() > deadlineMs) {
                    Log.w(TAG, "Timed out encoding 10-bit HEIC on ${cand.name} ($outputTiles/$totalTiles tiles)")
                    return false
                }

                // 1. Feed next tile if encoder has an available input buffer
                if (!inputEosSent) {
                    val inIdx = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        if (nextTile < totalTiles) {
                            val row = nextTile / gridCols
                            val col = nextTile % gridCols
                            val tileX = col * tileW
                            val tileY = row * tileH
                            val queuedBytes = fillP010Input(
                                codec = codec,
                                inputIndex = inIdx,
                                linearHandle = linearHandle,
                                tileX = tileX,
                                tileY = tileY,
                                tileW = tileW,
                                tileH = tileH,
                                sliceH = inSliceH,
                                fallbackStrideBytes = inStrideBytes,
                                fullRange = useFullRange,
                            )
                            if (queuedBytes <= 0) {
                                Log.w(TAG, "Failed filling P010 tile $nextTile on ${cand.name}")
                                return false
                            }
                            val ptsUs = nextTile.toLong() * 1_000_000L
                            val isLast = (nextTile == totalTiles - 1)
                            val flags = if (isLast) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                            codec.queueInputBuffer(inIdx, 0, queuedBytes, ptsUs, flags)
                            nextTile++
                            if (isLast) inputEosSent = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, 0, nextTile.toLong() * 1_000_000L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEosSent = true
                        }
                    }
                }

                // 2. Drain all ready output buffers
                var draining = true
                while (draining && !outputEos) {
                    val outIdx = codec.dequeueOutputBuffer(bufInfo, if (inputEosSent) TIMEOUT_US else 0L)
                    when {
                        outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> draining = false
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            if (muxerStarted) {
                                Log.w(TAG, "Output format changed after muxer started")
                                return false
                            }
                            val outFmt = codec.outputFormat
                            outFmt.setString(MediaFormat.KEY_MIME, MediaFormat.MIMETYPE_IMAGE_ANDROID_HEIC)
                            outFmt.setInteger(MediaFormat.KEY_WIDTH, width)
                            outFmt.setInteger(MediaFormat.KEY_HEIGHT, height)
                            outFmt.setInteger(MediaFormat.KEY_IS_DEFAULT, 1)
                            if (!outFmt.containsKey(MediaFormat.KEY_COLOR_STANDARD)) {
                                outFmt.setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
                            }
                            if (!outFmt.containsKey(MediaFormat.KEY_COLOR_TRANSFER)) {
                                outFmt.setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
                            }
                            if (!outFmt.containsKey(MediaFormat.KEY_COLOR_RANGE)) {
                                outFmt.setInteger(
                                    MediaFormat.KEY_COLOR_RANGE,
                                    if (useFullRange) MediaFormat.COLOR_RANGE_FULL else MediaFormat.COLOR_RANGE_LIMITED,
                                )
                            }
                            if (useGrid) {
                                outFmt.setInteger(MediaFormat.KEY_TILE_WIDTH, tileW)
                                outFmt.setInteger(MediaFormat.KEY_TILE_HEIGHT, tileH)
                                outFmt.setInteger(MediaFormat.KEY_GRID_ROWS, gridRows)
                                outFmt.setInteger(MediaFormat.KEY_GRID_COLUMNS, gridCols)
                            }
                            Log.d(TAG, "HEIF muxer format (${cand.name}): $outFmt")
                            trackIndex = muxer.addTrack(outFmt)
                            muxer.start()
                            muxerStarted = true
                        }
                        outIdx >= 0 -> {
                            val isCodecConfig = (bufInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            val isEos = (bufInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                            if (!isCodecConfig && bufInfo.size > 0 && muxerStarted && outputTiles < totalTiles) {
                                val outBuf = codec.getOutputBuffer(outIdx)
                                if (outBuf != null) {
                                    outBuf.position(bufInfo.offset)
                                    outBuf.limit(bufInfo.offset + bufInfo.size)
                                    val sampleInfo = MediaCodec.BufferInfo().apply {
                                        set(outBuf.position(), outBuf.remaining(), 0L, 0)
                                    }
                                    muxer.writeSampleData(trackIndex, outBuf, sampleInfo)
                                    outputTiles++
                                }
                            }
                            codec.releaseOutputBuffer(outIdx, false)
                            if (isEos) outputEos = true
                        }
                    }
                }
            }

            if (!muxerStarted || outputTiles < totalTiles) {
                Log.w(TAG, "Incomplete 10-bit HEIC output ($outputTiles/$totalTiles tiles) on ${cand.name}")
                return false
            }

            muxer.stop()
            muxerStarted = false
            return true
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            if (muxerStarted) {
                runCatching { muxer?.stop() }
            }
            runCatching { muxer?.release() }
        }
    }

    private fun fillP010Input(
        codec: MediaCodec,
        inputIndex: Int,
        linearHandle: Long,
        tileX: Int,
        tileY: Int,
        tileW: Int,
        tileH: Int,
        sliceH: Int,
        fallbackStrideBytes: Int,
        fullRange: Boolean,
    ): Int {
        // Prefer MediaCodec.getInputImage() because Image.Plane exposes exact byte strides & plane offsets.
        val image = runCatching { codec.getInputImage(inputIndex) }.getOrNull()
        if (image != null && image.planes.size >= 3) {
            val p0 = image.planes[0]
            val p1 = image.planes[1]
            val p2 = image.planes[2]
            if (tileX == 0 && tileY == 0) {
                Log.d(
                    TAG,
                    "P010 inputImage fmt=${image.format} (${image.width}x${image.height}) " +
                        "p0=(row=${p0.rowStride},px=${p0.pixelStride}) p1=(row=${p1.rowStride},px=${p1.pixelStride}) p2=(row=${p2.rowStride},px=${p2.pixelStride})"
                )
            }
            val ok = NativeEngine.nativeEncodeLinearTileToP010(
                linearHandle = linearHandle,
                tileX = tileX,
                tileY = tileY,
                tileW = tileW,
                tileH = tileH,
                fullRange = fullRange,
                yBuf = p0.buffer.slice(),
                yRowStride = p0.rowStride,
                uBuf = p1.buffer.slice(),
                uRowStride = p1.rowStride,
                uPixelStride = p1.pixelStride,
                vBuf = p2.buffer.slice(),
                vRowStride = p2.rowStride,
                vPixelStride = p2.pixelStride,
            )
            if (!ok) return -1
            val yBytes = p0.rowStride * max(tileH, sliceH)
            val uvBytes = p1.rowStride * ((tileH + 1) / 2)
            return yBytes + uvBytes
        }

        // Fallback: write directly into raw input ByteBuffer as semi-planar P010.
        val buf: ByteBuffer = codec.getInputBuffer(inputIndex) ?: return -1
        buf.clear()
        val yRowStride = max(fallbackStrideBytes, tileW * 2)
        val yPlaneBytes = yRowStride * max(tileH, sliceH)
        val uvPlaneBytes = yRowStride * ((tileH + 1) / 2)
        if (buf.capacity() < yPlaneBytes + uvPlaneBytes) return -1

        buf.position(0)
        val yView = buf.slice()
        buf.position(yPlaneBytes)
        val uView = buf.slice()
        buf.position(yPlaneBytes + 2)
        val vView = buf.slice()
        buf.position(0)

        val ok = NativeEngine.nativeEncodeLinearTileToP010(
            linearHandle = linearHandle,
            tileX = tileX,
            tileY = tileY,
            tileW = tileW,
            tileH = tileH,
            fullRange = fullRange,
            yBuf = yView,
            yRowStride = yRowStride,
            uBuf = uView,
            uRowStride = yRowStride,
            uPixelStride = 4,
            vBuf = vView,
            vRowStride = yRowStride,
            vPixelStride = 4,
        )
        return if (ok) yPlaneBytes + uvPlaneBytes else -1
    }

    private fun optInt(fmt: MediaFormat, key: String, defaultVal: Int): Int =
        if (fmt.containsKey(key)) runCatching { fmt.getInteger(key) }.getOrDefault(defaultVal) else defaultVal
}
