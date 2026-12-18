package studio.filmcomputer.android.camera

import android.content.Context
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.os.Build
import android.util.Range
import android.util.Rational
import android.util.Size
import java.util.Locale
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

data class RawSizeOption(
    val size: Size,
    val isMaxResolutionMode: Boolean,
) {
    val megapixels: Double get() = (size.width.toDouble() * size.height.toDouble()) / 1_000_000.0
    val label: String
        get() {
            val mp = megapixels
            val num = if (mp >= 40) "${mp.roundToInt()} MP" else String.format(Locale.US, "%.0f MP", mp)
            return if (isMaxResolutionMode) "$num ★" else num
        }
}

data class CameraLensInfo(
    val openCameraId: String,
    val physicalCameraId: String?, // non-null if accessed via logical camera
    val focalLengthMm: Float,
    val eq35Mm: Int,
    val zoomLabel: String,
    val sensorOrientation: Int,
    val rawSizes: List<RawSizeOption>,
    val jpegSizes: List<Size>,
    val previewSize: Size,
    val supportsUltraHighRes: Boolean,
    val aeCompRange: Range<Int>,
    val aeCompStep: Rational,
) {
    val supportsRaw: Boolean get() = rawSizes.isNotEmpty()
    val defaultRaw: RawSizeOption?
        get() = rawSizes.firstOrNull { !it.isMaxResolutionMode } ?: rawSizes.firstOrNull()
}

object CameraCapabilityScanner {

    fun scanBackLenses(context: Context): List<CameraLensInfo> {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val discovered = mutableListOf<CameraLensInfo>()
        val seenKeys = mutableSetOf<String>()

        fun inspect(openId: String, physId: String?) {
            val chars = runCatching { manager.getCameraCharacteristics(physId ?: openId) }.getOrNull() ?: return
            val facing = chars.get(CameraCharacteristics.LENS_FACING) ?: return
            if (facing != CameraCharacteristics.LENS_FACING_BACK) return

            val focal = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull() ?: 4.0f
            val physSize = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
            val eq35 = if (physSize != null && physSize.width > 0 && physSize.height > 0) {
                val diag = hypot(physSize.width.toDouble(), physSize.height.toDouble())
                ((focal / diag) * 43.2666).roundToInt().coerceIn(8, 600)
            } else 24

            val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
            val hasRawCap = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_RAW in caps
            val hasUltraHiRes = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_ULTRA_HIGH_RESOLUTION_SENSOR in caps

            val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: return
            val rawOptions = mutableListOf<RawSizeOption>()

            if (hasRawCap) {
                val stdRaw = map.getOutputSizes(ImageFormat.RAW_SENSOR) ?: emptyArray()
                stdRaw.sortedByDescending { it.width.toLong() * it.height.toLong() }
                    .forEach { s ->
                        if (rawOptions.none { it.size == s }) {
                            rawOptions.add(RawSizeOption(s, isMaxResolutionMode = false))
                        }
                    }

                if (hasUltraHiRes && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val maxMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP_MAXIMUM_RESOLUTION)
                    val hiRaw = maxMap?.getOutputSizes(ImageFormat.RAW_SENSOR) ?: emptyArray()
                    hiRaw.sortedByDescending { it.width.toLong() * it.height.toLong() }
                        .forEach { s ->
                            if (rawOptions.none { it.size == s }) {
                                rawOptions.add(RawSizeOption(s, isMaxResolutionMode = true))
                            }
                        }
                }
            }

            // Sort: smallest/standard first, or grouped cleanly by ascending MP so user can jump 12 -> 50 -> 200
            val distinctRaw = rawOptions
                .sortedBy { it.size.width.toLong() * it.size.height.toLong() }
                .fold(mutableListOf<RawSizeOption>()) { acc, opt ->
                    // Keep the largest of near-identical aspect/MP buckets (e.g. 4000x3000 vs 4000x2252)
                    val sameMp = acc.indexOfFirst { abs(it.megapixels - opt.megapixels) < 1.5 && it.isMaxResolutionMode == opt.isMaxResolutionMode }
                    if (sameMp >= 0) {
                        val existing = acc[sameMp]
                        val existRatio = existing.size.width.toDouble() / existing.size.height.toDouble()
                        val newRatio = opt.size.width.toDouble() / opt.size.height.toDouble()
                        if (abs(newRatio - 4.0 / 3.0) < abs(existRatio - 4.0 / 3.0)) acc[sameMp] = opt
                    } else {
                        acc.add(opt)
                    }
                    acc
                }

            val jpegSizes = (map.getOutputSizes(ImageFormat.JPEG) ?: emptyArray())
                .sortedByDescending { it.width.toLong() * it.height.toLong() }

            val previewChoices = (map.getOutputSizes(SurfaceTexture::class.java) ?: emptyArray())
                .filter { it.width <= 1920 && it.height <= 1440 }
                .sortedByDescending {
                    val ratioPenalty = abs((it.width.toDouble() / it.height.toDouble()) - 4.0 / 3.0)
                    it.width.toLong() * it.height.toLong() - (ratioPenalty * 2_000_000).toLong()
                }
            val preview = previewChoices.firstOrNull() ?: Size(1440, 1080)

            val orient = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
            val openChars = runCatching { manager.getCameraCharacteristics(openId) }.getOrDefault(chars)
            val aeRange = openChars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE) ?: Range(-12, 12)
            val aeStep = openChars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP) ?: Rational(1, 6)

            // Deduplicate lenses that share the exact same physical ID
            val key = physId ?: openId
            if (key in seenKeys) return
            seenKeys.add(key)

            discovered.add(
                CameraLensInfo(
                    openCameraId = openId,
                    physicalCameraId = physId,
                    focalLengthMm = focal,
                    eq35Mm = eq35,
                    zoomLabel = "",
                    sensorOrientation = orient,
                    rawSizes = distinctRaw,
                    jpegSizes = jpegSizes,
                    previewSize = preview,
                    supportsUltraHighRes = hasUltraHiRes,
                    aeCompRange = aeRange,
                    aeCompStep = aeStep,
                )
            )
        }

        val ids = runCatching { manager.cameraIdList }.getOrDefault(emptyArray())
        for (id in ids) {
            val chars = runCatching { manager.getCameraCharacteristics(id) }.getOrNull() ?: continue
            val facing = chars.get(CameraCharacteristics.LENS_FACING) ?: continue
            if (facing != CameraCharacteristics.LENS_FACING_BACK) continue
            val physIds = chars.physicalCameraIds
            if (physIds.isNotEmpty()) {
                // On logical multi-camera (e.g. S24 Ultra ID 0), inspect each physical sensor
                for (pid in physIds) {
                    if (pid in ids) {
                        inspect(pid, null) // prefer direct open if exposed standalone
                    } else {
                        inspect(id, pid)
                    }
                }
            } else {
                inspect(id, null)
            }
        }

        // If nothing found (fallback), inspect ID 0 directly
        if (discovered.isEmpty() && ids.isNotEmpty()) {
            inspect(ids.first(), null)
        }

        // Sort by 35mm-eq focal length and prefer lenses with RAW support
        val sorted = discovered.sortedWith(compareBy<CameraLensInfo> { it.eq35Mm }.thenByDescending { it.supportsRaw })

        // Deduplicate by focal length if a vendor exposes both logical and physical copies of the same lens
        val deduped = mutableListOf<CameraLensInfo>()
        for (lens in sorted) {
            val dupIdx = deduped.indexOfFirst { abs(it.eq35Mm - lens.eq35Mm) <= 2 }
            if (dupIdx >= 0) {
                val cur = deduped[dupIdx]
                // Prefer the entry with more RAW tiers (e.g., 12MP + 50MP) or direct open
                if (lens.rawSizes.size > cur.rawSizes.size || (lens.rawSizes.size == cur.rawSizes.size && lens.physicalCameraId == null)) {
                    deduped[dupIdx] = lens
                }
            } else {
                deduped.add(lens)
            }
        }

        // Find the main 1x wide lens (closest to 24mm eq, or highest MP)
        val mainEq = deduped.minByOrNull { abs(it.eq35Mm - 24) }?.eq35Mm?.coerceAtLeast(18) ?: 24
        return deduped.map { l ->
            val ratio = l.eq35Mm.toDouble() / mainEq.toDouble()
            val lbl = when {
                ratio < 0.8 -> String.format(Locale.US, "%.1f×", ratio)
                ratio < 1.3 -> "1×"
                else -> "${ratio.roundToInt()}×"
            }
            l.copy(zoomLabel = lbl)
        }
    }
}
