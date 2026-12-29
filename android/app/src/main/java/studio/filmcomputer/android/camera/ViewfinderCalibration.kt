package studio.filmcomputer.android.camera

import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.ColorSpaceTransform
import android.hardware.camera2.params.RggbChannelVector
import android.hardware.camera2.params.TonemapCurve
import android.util.Rational
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.pow

/**
 * Static per-lens DNG calibration matrices derived from [CameraCharacteristics],
 * matching LibRaw's exact `identify.cpp` + `cam_xyz_coeff` + `output_color = 8` (Rec.2020)
 * decoding of DNGs produced by `DngCreator`.
 */
data class SensorDngCalibration(
    val selectedIlluminant: Int,
    val preMul: DoubleArray,      // 3 daylight WB multipliers (LibRaw pre_mul)
    val rgbCamInv: DoubleArray,   // 3x3 row-major normalized cam_rgb (sRGB -> sensor-WB)
    val outCam: DoubleArray,      // 3x3 row-major sensor-WB -> linear Rec.2020 (LibRaw out_cam)
)

/**
 * Preview Camera2 tonemap selection priority to prevent vendor adaptive HDR overexposure:
 * prefer standard sRGB preset, fall back to an explicit IEC sRGB contrast curve on devices
 * lacking `TONEMAP_MODE_PRESET_CURVE` (such as Galaxy S24 Ultra), and only use HIGH_QUALITY
 * when neither deterministic mode is supported.
 */
enum class PreviewTonemapChoice {
    PRESET_SRGB,
    CONTRAST_SRGB,
    HIGH_QUALITY,
}

/**
 * Per-frame color & tone calibration pairing a live Camera2 preview frame's
 * [CaptureResult.SENSOR_TIMESTAMP] with exact 3x3 matrices mapping linearized
 * preview RGB directly into LibRaw's linear Rec.2020 space for both:
 *  - camera-WB stocks (`use_camera_wb = 1`)
 *  - daylight-gate stocks (`use_camera_wb = 0`: CineStill 800T and One-light mode)
 */
data class FrameColorCalibration(
    val timestampNs: Long,
    val camWbRec2020: FloatArray,     // 9 floats, row-major
    val daylightRec2020: FloatArray,  // 9 floats, row-major
    val invTonemap: FloatArray?,      // optional 256*3 floats (R, G, B rows) when HAL isn't sRGB
    val usedFullIspCalibration: Boolean,
    val ispWhiteRgb: FloatArray?,     // implied ISP linear sRGB for neutral gray (for diagnostics)
)

object ViewfinderCalibration {
    const val INV_TONEMAP_SAMPLES = 256

    // Exact standard Rec.709 / sRGB linear -> Rec.2020 linear (matches photo.py & LibRaw)
    val DEFAULT_SRGB_TO_REC2020: FloatArray = floatArrayOf(
        0.6274039f, 0.3292830f, 0.0433131f,
        0.0690973f, 0.9195404f, 0.0113623f,
        0.0163914f, 0.0880133f, 0.8955953f,
    )

    // LibRaw_constants::xyz_rgb (src/tables/colorconst.cpp:17)
    private val LIBRAW_XYZ_RGB = doubleArrayOf(
        0.4124564, 0.3575761, 0.1804375,
        0.2126729, 0.7151522, 0.0721750,
        0.0193339, 0.1191920, 0.9503041,
    )

    // LibRaw_constants::rec2020_rgb (src/tables/colorconst.cpp:54)
    private val LIBRAW_REC2020_RGB = doubleArrayOf(
        0.627452, 0.329249, 0.043299,
        0.069109, 0.919531, 0.011360,
        0.016398, 0.088030, 0.895572,
    )

    private val IDENTITY_3X3 = doubleArrayOf(
        1.0, 0.0, 0.0,
        0.0, 1.0, 0.0,
        0.0, 0.0, 1.0,
    )

    private const val ILL_DAYLIGHT = 1   // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_DAYLIGHT
    private const val ILL_FLASH = 4      // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_FLASH
    private const val ILL_D55 = 20       // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_D55
    private const val ILL_D65 = 21       // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_D65
    private const val ILL_D75 = 22       // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_D75
    private const val ILL_D50 = 23       // CameraMetadata.SENSOR_REFERENCE_ILLUMINANT1_D50

    fun fromCharacteristics(chars: CameraCharacteristics): SensorDngCalibration? {
        val ill1 = chars.get(CameraCharacteristics.SENSOR_REFERENCE_ILLUMINANT1) ?: return null
        val cm1 = chars.get(CameraCharacteristics.SENSOR_COLOR_TRANSFORM1)?.let(::extractMatrix3x3) ?: return null
        val cc1 = chars.get(CameraCharacteristics.SENSOR_CALIBRATION_TRANSFORM1)?.let(::extractMatrix3x3)
        val ill2 = chars.get(CameraCharacteristics.SENSOR_REFERENCE_ILLUMINANT2)?.toInt()
        val cm2 = chars.get(CameraCharacteristics.SENSOR_COLOR_TRANSFORM2)?.let(::extractMatrix3x3)
        val cc2 = chars.get(CameraCharacteristics.SENSOR_CALIBRATION_TRANSFORM2)?.let(::extractMatrix3x3)
        return buildSensorCalibration(ill1, cm1, cc1, ill2, cm2, cc2)
    }

    /**
     * Pure-math constructor mirroring LibRaw::identify.cpp (1381–1425) + LibRaw::cam_xyz_coeff
     * (utils_dcraw.cpp:282–313) + LibRaw::convert_to_rgb (postprocessing_utils_dcrdefs.cpp:98).
     */
    fun buildSensorCalibration(
        ill1: Int,
        cm1: DoubleArray,
        cc1: DoubleArray?,
        ill2: Int?,
        cm2: DoubleArray?,
        cc2: DoubleArray?,
    ): SensorDngCalibration? {
        if (cm1.size < 9) return null
        val useSlot2 = if (ill2 != null && cm2 != null && cm2.size >= 9) {
            when {
                ill1 == ILL_D65 -> false
                ill2 == ILL_D65 -> true
                isDaylightIlluminant(ill1) -> false
                isDaylightIlluminant(ill2) -> true
                else -> false
            }
        } else {
            false
        }
        val selectedIll = if (useSlot2) ill2!! else ill1
        val cm = if (useSlot2) cm2!! else cm1
        val cc = (if (useSlot2) cc2 else cc1)?.takeIf { it.size >= 9 && isFiniteMatrix(it) } ?: IDENTITY_3X3
        if (!isFiniteMatrix(cm)) return null

        // cam_xyz = cc * cm
        val camXyz = mul3x3(cc, cm)
        // cam_rgb = cam_xyz * xyz_rgb
        val camRgb = mul3x3(camXyz, LIBRAW_XYZ_RGB)

        val preMul = DoubleArray(3)
        val camRgbNorm = DoubleArray(9)
        for (i in 0..2) {
            val rowSum = camRgb[3 * i] + camRgb[3 * i + 1] + camRgb[3 * i + 2]
            if (!rowSum.isFinite() || rowSum <= 1e-5) return null
            preMul[i] = 1.0 / rowSum
            for (j in 0..2) {
                camRgbNorm[3 * i + j] = camRgb[3 * i + j] / rowSum
            }
        }

        val rgbCam = invert3x3(camRgbNorm) ?: return null
        val outCam = mul3x3(LIBRAW_REC2020_RGB, rgbCam)
        if (!isFiniteMatrix(outCam)) return null

        return SensorDngCalibration(
            selectedIlluminant = selectedIll,
            preMul = preMul,
            rgbCamInv = camRgbNorm,
            outCam = outCam,
        )
    }

    fun fromCaptureResult(
        sensor: SensorDngCalibration?,
        result: TotalCaptureResult,
    ): FrameColorCalibration {
        val ts = result.get(CaptureResult.SENSOR_TIMESTAMP) ?: 0L
        val neutralRationals = result.get(CaptureResult.SENSOR_NEUTRAL_COLOR_POINT)
        val neutral = if (neutralRationals != null && neutralRationals.size >= 3) {
            doubleArrayOf(
                neutralRationals[0].toDouble(),
                neutralRationals[1].toDouble(),
                neutralRationals[2].toDouble(),
            )
        } else null

        val gainsObj: RggbChannelVector? = result.get(CaptureResult.COLOR_CORRECTION_GAINS)
        val ispGains = if (gainsObj != null) {
            doubleArrayOf(
                gainsObj.red.toDouble(),
                0.5 * (gainsObj.greenEven.toDouble() + gainsObj.greenOdd.toDouble()),
                gainsObj.blue.toDouble(),
            )
        } else null

        val ispTransform = result.get(CaptureResult.COLOR_CORRECTION_TRANSFORM)?.let(::extractMatrix3x3)

        val tonemapMode = result.get(CaptureResult.TONEMAP_MODE)
        val tonemapPreset = result.get(CaptureResult.TONEMAP_PRESET_CURVE)
        val invTonemap = if (
            tonemapMode == CameraMetadata.TONEMAP_MODE_PRESET_CURVE &&
            (tonemapPreset == null || tonemapPreset == CameraMetadata.TONEMAP_PRESET_CURVE_SRGB)
        ) {
            null
        } else {
            result.get(CaptureResult.TONEMAP_CURVE)?.let(::extractInverseTonemap)
        }

        return computeFrameCalibration(
            timestampNs = ts,
            sensor = sensor,
            neutral = neutral,
            ispGains = ispGains,
            ispTransform = ispTransform,
            invTonemap = invTonemap,
        )
    }

    /**
     * Pure-math per-frame calibration solver:
     * Given the static DNG calibration [sensor] and live per-frame [neutral] (`SENSOR_NEUTRAL_COLOR_POINT`),
     * [ispGains] (`COLOR_CORRECTION_GAINS`), and [ispTransform] (`COLOR_CORRECTION_TRANSFORM`),
     * derives exact 3x3 matrices mapping linearized preview sRGB directly into LibRaw's Rec.2020 space.
     *
     * Guarded against placeholder/unpopulated HAL gains (`[1, 1, 1, 1]`) and ill-conditioned matrices.
     */
    fun computeFrameCalibration(
        timestampNs: Long,
        sensor: SensorDngCalibration?,
        neutral: DoubleArray?,
        ispGains: DoubleArray?,
        ispTransform: DoubleArray?,
        invTonemap: FloatArray? = null,
    ): FrameColorCalibration {
        val defaultCamWb = DEFAULT_SRGB_TO_REC2020.copyOf()
        val defaultDaylight = DEFAULT_SRGB_TO_REC2020.copyOf()

        if (sensor == null || neutral == null || neutral.size < 3 ||
            neutral.any { !it.isFinite() || it <= 1e-3 || it > 1e3 }
        ) {
            return FrameColorCalibration(
                timestampNs = timestampNs,
                camWbRec2020 = defaultCamWb,
                daylightRec2020 = defaultDaylight,
                invTonemap = invTonemap,
                usedFullIspCalibration = false,
                ispWhiteRgb = null,
            )
        }

        val camMul = doubleArrayOf(1.0 / neutral[0], 1.0 / neutral[1], 1.0 / neutral[2])

        // Daylight-gate Rec.2020 color of a scene neutral gray (LibRaw use_camera_wb = 0)
        val preMulTimesN = doubleArrayOf(
            sensor.preMul[0] * neutral[0],
            sensor.preMul[1] * neutral[1],
            sensor.preMul[2] * neutral[2],
        )
        val rNeutral = mulMatVec(sensor.outCam, preMulTimesN)
        val yNeutral = rec2020Y(max(0.0, rNeutral[0]), max(0.0, rNeutral[1]), max(0.0, rNeutral[2]))

        // Validate live ISP gains + transform and verify the implied white point is physically plausible
        val fullResult = if (ispGains != null && ispTransform != null &&
            ispGains.size >= 3 && ispTransform.size >= 9 &&
            ispGains.all { it.isFinite() && it > 0.05 && it < 100.0 } &&
            isPlausibleIspTransform(ispTransform)
        ) {
            val invMIsp = invert3x3(ispTransform)
            val gn = doubleArrayOf(
                ispGains[0] * neutral[0],
                ispGains[1] * neutral[1],
                ispGains[2] * neutral[2],
            )
            val wIsp = mulMatVec(ispTransform, gn)
            val yIsp = srgbY(wIsp[0], wIsp[1], wIsp[2])
            if (invMIsp != null && yIsp.isFinite() && yIsp > 1e-4 &&
                wIsp[0] / yIsp in 0.45..2.20 &&
                wIsp[1] / yIsp in 0.72..1.35 &&
                wIsp[2] / yIsp in 0.45..2.20
            ) {
                // Camera-WB: K_camWb = yIsp * outCam * diag(camMul / g) * inv(M_isp)
                val ratioCam = doubleArrayOf(
                    yIsp * camMul[0] / ispGains[0],
                    yIsp * camMul[1] / ispGains[1],
                    yIsp * camMul[2] / ispGains[2],
                )
                val kCamWb = mul3x3(mulMatDiag(sensor.outCam, ratioCam), invMIsp)

                // Daylight-gate: K_dg = (yIsp / yNeutral) * outCam * diag(preMul / g) * inv(M_isp)
                val kDaylight = if (yNeutral.isFinite() && yNeutral > 1e-5) {
                    val scaleDg = yIsp / yNeutral
                    val ratioDg = doubleArrayOf(
                        scaleDg * sensor.preMul[0] / ispGains[0],
                        scaleDg * sensor.preMul[1] / ispGains[1],
                        scaleDg * sensor.preMul[2] / ispGains[2],
                    )
                    mul3x3(mulMatDiag(sensor.outCam, ratioDg), invMIsp)
                } else null

                val camOk = isPlausibleOutputMatrix(kCamWb, wIsp, yIsp, maxAbs = 6.0)
                if (camOk && kDaylight != null && isPlausibleOutputMatrix(kDaylight, wIsp, yIsp, maxAbs = 8.0)) {
                    Triple(
                        toFloatArray(kCamWb),
                        toFloatArray(kDaylight),
                        floatArrayOf((wIsp[0] / yIsp).toFloat(), (wIsp[1] / yIsp).toFloat(), (wIsp[2] / yIsp).toFloat()),
                    )
                } else null
            } else null
        } else null

        if (fullResult != null) {
            return FrameColorCalibration(
                timestampNs = timestampNs,
                camWbRec2020 = fullResult.first,
                daylightRec2020 = fullResult.second,
                invTonemap = invTonemap,
                usedFullIspCalibration = true,
                ispWhiteRgb = fullResult.third,
            )
        }

        // Fallback when ISP gains/transform are absent or rejected by plausibility guard:
        // Camera-WB stays on standard sRGB -> Rec.2020, while Daylight-gate still applies the exact
        // sensor-domain daylight transform outCam * diag(preMul * n) * rgbCamInv / yNeutral!
        val fallbackDaylight = if (yNeutral.isFinite() && yNeutral > 1e-5) {
            val scale = 1.0 / yNeutral
            val diag = doubleArrayOf(
                scale * preMulTimesN[0],
                scale * preMulTimesN[1],
                scale * preMulTimesN[2],
            )
            val kDg = mul3x3(mulMatDiag(sensor.outCam, diag), sensor.rgbCamInv)
            val ones = doubleArrayOf(1.0, 1.0, 1.0)
            if (isPlausibleOutputMatrix(kDg, ones, 1.0, maxAbs = 8.0)) toFloatArray(kDg) else defaultDaylight
        } else defaultDaylight

        return FrameColorCalibration(
            timestampNs = timestampNs,
            camWbRec2020 = defaultCamWb,
            daylightRec2020 = fallbackDaylight,
            invTonemap = invTonemap,
            usedFullIspCalibration = false,
            ispWhiteRgb = null,
        )
    }

    /**
     * Inverts a 3-channel Camera2 [TonemapCurve] onto a 256x3 LUT (`[0..255] / 255 -> linear [0..1]`).
     * Returns `null` if the curve is already within 0.012 of standard IEC sRGB (so the shader keeps
     * exact analytic `srgbToLin`) or if the curve data is malformed / non-monotonic.
     */
    fun extractInverseTonemap(curve: TonemapCurve): FloatArray? {
        val channels = Array(3) { ch ->
            val count = curve.getPointCount(ch)
            if (count < 2) return null
            val pts = FloatArray(count * 2)
            curve.copyColorCurve(ch, pts, 0)
            pts
        }
        return invertTonemapChannels(channels[0], channels[1], channels[2])
    }

    fun invertTonemapChannels(red: FloatArray, green: FloatArray, blue: FloatArray): FloatArray? {
        val channels = arrayOf(red, green, blue)
        var maxDeviationFromSrgb = 0.0
        val out = FloatArray(INV_TONEMAP_SAMPLES * 3)

        for (c in 0..2) {
            val pts = channels[c]
            val n = pts.size / 2
            if (n < 2) return null

            // Validate monotonic non-decreasing (x_in, y_out) curve spanning [0, 1]
            var prevX = -1f
            var prevY = -1f
            for (i in 0 until n) {
                val x = pts[2 * i]
                val y = pts[2 * i + 1]
                if (!x.isFinite() || !y.isFinite() || x < -1e-3f || x > 1.001f || y < -1e-3f || y > 1.001f) return null
                if (x + 1e-5f < prevX || y + 1e-5f < prevY) return null
                prevX = x
                prevY = y
            }
            if (pts[0] > 0.02f || pts[1] > 0.05f || pts[2 * (n - 1)] < 0.98f || pts[2 * (n - 1) + 1] < 0.95f) {
                return null
            }

            // Invert y -> x on uniform y grid
            var seg = 0
            val base = c * INV_TONEMAP_SAMPLES
            for (i in 0 until INV_TONEMAP_SAMPLES) {
                val y = i.toFloat() / (INV_TONEMAP_SAMPLES - 1).toFloat()
                while (seg < n - 2 && pts[2 * (seg + 1) + 1] < y) seg++
                val x0 = pts[2 * seg].coerceIn(0f, 1f)
                val y0 = pts[2 * seg + 1].coerceIn(0f, 1f)
                val x1 = pts[2 * (seg + 1)].coerceIn(0f, 1f)
                val y1 = pts[2 * (seg + 1) + 1].coerceIn(0f, 1f)
                val x = when {
                    y <= y0 -> x0
                    y >= y1 -> x1
                    y1 - y0 > 1e-6f -> x0 + (x1 - x0) * ((y - y0) / (y1 - y0))
                    else -> 0.5f * (x0 + x1)
                }.coerceIn(0f, 1f)
                out[base + i] = x

                val srgbLin = srgbToLinDouble(y.toDouble())
                maxDeviationFromSrgb = max(maxDeviationFromSrgb, abs(x.toDouble() - srgbLin))
            }
        }

        return if (maxDeviationFromSrgb < 0.012) null else out
    }

    private fun extractMatrix3x3(transform: ColorSpaceTransform): DoubleArray? {
        val rationals = arrayOfNulls<Rational>(9)
        transform.copyElements(rationals, 0)
        val out = DoubleArray(9)
        for (i in 0..8) {
            val r = rationals[i] ?: return null
            if (r.denominator == 0) return null
            val v = r.toDouble()
            if (!v.isFinite()) return null
            out[i] = v
        }
        return out
    }

    private fun isDaylightIlluminant(ill: Int): Boolean =
        ill == ILL_DAYLIGHT || ill == ILL_FLASH || ill == ILL_D55 || ill == ILL_D65 || ill == ILL_D75 || ill == ILL_D50

    private fun isFiniteMatrix(m: DoubleArray): Boolean = m.size >= 9 && (0..8).all { m[it].isFinite() }

    private fun isPlausibleIspTransform(m: DoubleArray): Boolean {
        if (!isFiniteMatrix(m)) return false
        val det = det3x3(m)
        if (!det.isFinite() || abs(det) < 0.10 || abs(det) > 10.0) return false
        for (i in 0..2) {
            val rowSum = m[3 * i] + m[3 * i + 1] + m[3 * i + 2]
            if (rowSum < 0.65 || rowSum > 1.40) return false
        }
        return true
    }

    private fun isPlausibleOutputMatrix(
        k: DoubleArray,
        neutralInput: DoubleArray,
        expectedY: Double,
        maxAbs: Double,
    ): Boolean {
        if (!isFiniteMatrix(k)) return false
        for (i in 0..8) if (abs(k[i]) > maxAbs) return false
        val mapped = mulMatVec(k, neutralInput)
        if (mapped.any { !it.isFinite() || it < -0.05 }) return false
        val yOut = rec2020Y(max(0.0, mapped[0]), max(0.0, mapped[1]), max(0.0, mapped[2]))
        if (!yOut.isFinite() || expectedY <= 1e-6) return false
        val ratio = yOut / expectedY
        return ratio in 0.70..1.40
    }

    private fun srgbToLinDouble(c: Double): Double =
        if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)

    private fun srgbY(r: Double, g: Double, b: Double): Double =
        0.2126390059 * r + 0.7151686788 * g + 0.0721923154 * b

    private fun rec2020Y(r: Double, g: Double, b: Double): Double =
        0.262700212 * r + 0.6779980715 * g + 0.0593017165 * b

    private fun mul3x3(a: DoubleArray, b: DoubleArray): DoubleArray {
        val out = DoubleArray(9)
        for (i in 0..2) {
            for (j in 0..2) {
                out[3 * i + j] = a[3 * i] * b[j] + a[3 * i + 1] * b[3 + j] + a[3 * i + 2] * b[6 + j]
            }
        }
        return out
    }

    private fun mulMatDiag(m: DoubleArray, d: DoubleArray): DoubleArray {
        val out = DoubleArray(9)
        for (i in 0..2) {
            for (j in 0..2) {
                out[3 * i + j] = m[3 * i + j] * d[j]
            }
        }
        return out
    }

    private fun mulMatVec(m: DoubleArray, v: DoubleArray): DoubleArray = doubleArrayOf(
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
    )

    private fun det3x3(m: DoubleArray): Double =
        m[0] * (m[4] * m[8] - m[5] * m[7]) -
            m[1] * (m[3] * m[8] - m[5] * m[6]) +
            m[2] * (m[3] * m[7] - m[4] * m[6])

    private fun invert3x3(m: DoubleArray): DoubleArray? {
        val det = det3x3(m)
        if (!det.isFinite() || abs(det) < 1e-12) return null
        val invDet = 1.0 / det
        return doubleArrayOf(
            (m[4] * m[8] - m[5] * m[7]) * invDet,
            (m[2] * m[7] - m[1] * m[8]) * invDet,
            (m[1] * m[5] - m[2] * m[4]) * invDet,
            (m[5] * m[6] - m[3] * m[8]) * invDet,
            (m[0] * m[8] - m[2] * m[6]) * invDet,
            (m[2] * m[3] - m[0] * m[5]) * invDet,
            (m[3] * m[7] - m[4] * m[6]) * invDet,
            (m[1] * m[6] - m[0] * m[7]) * invDet,
            (m[0] * m[4] - m[1] * m[3]) * invDet,
        )
    }

    /**
     * Selects the Camera2 preview tonemap mode in strict preference order:
     * `PRESET_CURVE` (sRGB) -> `CONTRAST_CURVE` (explicit IEC sRGB curve when `maxCurvePoints >= 16`)
     * -> `HIGH_QUALITY` only when neither deterministic sRGB mode is exposed by the HAL.
     */
    fun selectPreviewTonemap(availableModes: IntArray, maxCurvePoints: Int): PreviewTonemapChoice {
        if (CameraMetadata.TONEMAP_MODE_PRESET_CURVE in availableModes) {
            return PreviewTonemapChoice.PRESET_SRGB
        }
        if (CameraMetadata.TONEMAP_MODE_CONTRAST_CURVE in availableModes && maxCurvePoints >= 16) {
            return PreviewTonemapChoice.CONTRAST_SRGB
        }
        return PreviewTonemapChoice.HIGH_QUALITY
    }

    /**
     * Builds paired `(in, out)` points for `TonemapCurve` encoding the IEC 61966-2-1 sRGB
     * transfer curve. Quadratic input spacing packs extra control points near black where
     * sRGB bends steeply.
     */
    fun buildSrgbTonemapPoints(pointCount: Int): FloatArray {
        val n = pointCount.coerceIn(2, 64)
        val pts = FloatArray(n * 2)
        for (i in 0 until n) {
            val t = i.toDouble() / (n - 1).toDouble()
            val x = if (i == n - 1) 1.0 else t * t
            val y = if (x <= 0.0031308) 12.92 * x else 1.055 * x.pow(1.0 / 2.4) - 0.055
            pts[2 * i] = x.toFloat().coerceIn(0f, 1f)
            pts[2 * i + 1] = y.toFloat().coerceIn(0f, 1f)
        }
        return pts
    }

    private fun toFloatArray(d: DoubleArray): FloatArray = FloatArray(9) { d[it].toFloat() }
}
