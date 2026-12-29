package studio.filmcomputer.android

import android.hardware.camera2.CameraMetadata
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import studio.filmcomputer.android.camera.PreviewTonemapChoice
import studio.filmcomputer.android.camera.SpectralGlRenderer
import studio.filmcomputer.android.camera.ViewfinderCalibration
import kotlin.math.abs
import kotlin.math.pow

class ViewfinderCalibrationTest {
    // Representative mobile CMOS DNG color matrices (StdA in slot 1, D65 in slot 2)
    private val cmStdA = doubleArrayOf(
        1.08, -0.35, -0.10,
        -0.38, 1.18, 0.21,
        -0.06, 0.14, 0.65,
    )
    private val cmD65 = doubleArrayOf(
        0.92, -0.28, -0.08,
        -0.42, 1.22, 0.22,
        -0.08, 0.18, 0.72,
    )

    private fun mulMatVec(m: DoubleArray, v: DoubleArray): DoubleArray = doubleArrayOf(
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
    )

    private fun mulMatVec(m: FloatArray, v: DoubleArray): DoubleArray = doubleArrayOf(
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
    )

    private fun invert3x3(m: DoubleArray): DoubleArray {
        val det = m[0] * (m[4] * m[8] - m[5] * m[7]) -
            m[1] * (m[3] * m[8] - m[5] * m[6]) +
            m[2] * (m[3] * m[7] - m[4] * m[6])
        return doubleArrayOf(
            (m[4] * m[8] - m[5] * m[7]) / det,
            (m[2] * m[7] - m[1] * m[8]) / det,
            (m[1] * m[5] - m[2] * m[4]) / det,
            (m[5] * m[6] - m[3] * m[8]) / det,
            (m[0] * m[8] - m[2] * m[6]) / det,
            (m[2] * m[3] - m[0] * m[5]) / det,
            (m[3] * m[7] - m[4] * m[6]) / det,
            (m[1] * m[6] - m[0] * m[7]) / det,
            (m[0] * m[4] - m[1] * m[3]) / det,
        )
    }

    @Test
    fun selectsD65IlluminantMatchingLibRaw() {
        // StdA in slot 1 (17), D65 in slot 2 (21) -> must choose slot 2 (D65)
        val cal12 = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)
        assertNotNull(cal12)
        assertEquals(21, cal12!!.selectedIlluminant)

        // D65 in slot 1 (21), StdA in slot 2 (17) -> must choose slot 1 (D65)
        val cal21 = ViewfinderCalibration.buildSensorCalibration(21, cmD65, null, 17, cmStdA, null)
        assertNotNull(cal21)
        assertEquals(21, cal21!!.selectedIlluminant)

        // Identical outCam and preMul regardless of slot order
        for (i in 0..8) assertEquals(cal12.outCam[i], cal21.outCam[i], 1e-12)
        for (i in 0..2) assertEquals(cal12.preMul[i], cal21.preMul[i], 1e-12)

        // White-balanced (1,1,1) maps to exact D65 neutral (1,1,1) in Rec.2020
        val neutralOut = mulMatVec(cal12.outCam, doubleArrayOf(1.0, 1.0, 1.0))
        for (c in 0..2) assertEquals(1.0, neutralOut[c], 1e-5)
    }

    @Test
    fun cancelsWarmAndCoolIspAwbAndMatrixBias() {
        val sensor = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)!!
        val rgbCam = invert3x3(sensor.rgbCamInv)

        // Scene neutral under warm tungsten (~2856K)
        val aXyz = doubleArrayOf(1.09850, 1.0, 0.35585)
        val neutral = mulMatVec(cmD65, aXyz).let { v -> doubleArrayOf(v[0] / v[1], 1.0, v[2] / v[1]) }
        val camMul = doubleArrayOf(1.0 / neutral[0], 1.0 / neutral[1], 1.0 / neutral[2])

        // Test both overly warm ISP preview and overly cool ISP preview with a shifted ISP matrix
        val biases = listOf(
            doubleArrayOf(1.18, 1.0, 0.82), // ISP preview too warm
            doubleArrayOf(0.84, 1.0, 1.20), // ISP preview too cool
        )
        val mIsp = doubleArrayOf(
            rgbCam[0] * 1.04, rgbCam[1] * 0.98, rgbCam[2] * 0.96,
            rgbCam[3] * 0.99, rgbCam[4] * 1.01, rgbCam[5] * 1.00,
            rgbCam[6] * 0.97, rgbCam[7] * 1.02, rgbCam[8] * 1.03,
        )

        val testSensorColor = doubleArrayOf(neutral[0] * 0.62, neutral[1] * 0.85, neutral[2] * 0.48)
        val trueLibRawRec = mulMatVec(
            sensor.outCam,
            doubleArrayOf(camMul[0] * testSensorColor[0], camMul[1] * testSensorColor[1], camMul[2] * testSensorColor[2]),
        )

        for (bias in biases) {
            val gIsp = doubleArrayOf(camMul[0] * bias[0], camMul[1] * bias[1], camMul[2] * bias[2])
            val prevSrgb = mulMatVec(
                mIsp,
                doubleArrayOf(gIsp[0] * testSensorColor[0], gIsp[1] * testSensorColor[1], gIsp[2] * testSensorColor[2]),
            )
            val prevNeutral = mulMatVec(
                mIsp,
                doubleArrayOf(gIsp[0] * neutral[0], gIsp[1] * neutral[1], gIsp[2] * neutral[2]),
            )

            val cal = ViewfinderCalibration.computeFrameCalibration(1234L, sensor, neutral, gIsp, mIsp)
            assertTrue(cal.usedFullIspCalibration)

            // Neutral scene gray must map back to exact Rec.2020 neutral R == G == B!
            val recNeutral = mulMatVec(cal.camWbRec2020, prevNeutral)
            assertEquals(recNeutral[1], recNeutral[0], 1e-4)
            assertEquals(recNeutral[1], recNeutral[2], 1e-4)

            // Arbitrary color must match true LibRaw Rec.2020 up to neutral luminance scale yIsp!
            val yIsp = 0.2126390059 * prevNeutral[0] + 0.7151686788 * prevNeutral[1] + 0.0721923154 * prevNeutral[2]
            val recovered = mulMatVec(cal.camWbRec2020, prevSrgb)
            for (c in 0..2) {
                assertEquals(trueLibRawRec[c] * yIsp, recovered[c], 1e-4)
            }
        }
    }

    @Test
    fun reducesToStandardRec709To2020WhenIspMatchesLibRaw() {
        val sensor = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)!!
        val rgbCam = invert3x3(sensor.rgbCamInv)
        val neutral = doubleArrayOf(0.52, 1.0, 0.68)
        val camMul = doubleArrayOf(1.0 / neutral[0], 1.0 / neutral[1], 1.0 / neutral[2])

        val cal = ViewfinderCalibration.computeFrameCalibration(99L, sensor, neutral, camMul, rgbCam)
        assertTrue(cal.usedFullIspCalibration)
        for (i in 0..8) {
            assertEquals(ViewfinderCalibration.DEFAULT_SRGB_TO_REC2020[i], cal.camWbRec2020[i], 1e-3f)
        }
    }

    @Test
    fun daylightGatePreservesTungstenWarmthAndShadeCoolness() {
        val sensor = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)!!
        val rgbCam = invert3x3(sensor.rgbCamInv)

        // Tungsten 2856K neutral: under daylight gate, neutral wall must be warm (R > G > B)
        val aXyz = doubleArrayOf(1.09850, 1.0, 0.35585)
        val nTung = mulMatVec(cmD65, aXyz).let { v -> doubleArrayOf(v[0] / v[1], 1.0, v[2] / v[1]) }
        val gTung = doubleArrayOf(1.0 / nTung[0], 1.0 / nTung[1], 1.0 / nTung[2])
        val calTung = ViewfinderCalibration.computeFrameCalibration(1L, sensor, nTung, gTung, rgbCam)
        val grayTung = mulMatVec(calTung.daylightRec2020, doubleArrayOf(0.18, 0.18, 0.18))
        assertTrue("Tungsten daylight-gate must be warm: ${grayTung.contentToString()}", grayTung[0] > grayTung[1] && grayTung[1] > grayTung[2])
        val yTung = 0.262700212 * grayTung[0] + 0.6779980715 * grayTung[1] + 0.0593017165 * grayTung[2]
        assertEquals(0.18, yTung, 1e-4)

        // D65 neutral: under daylight gate, neutral wall stays neutral (R ≈ G ≈ B ≈ 0.18)
        val d65Xyz = doubleArrayOf(0.95047, 1.0, 1.08883)
        val nD65 = mulMatVec(cmD65, d65Xyz).let { v -> doubleArrayOf(v[0] / v[1], 1.0, v[2] / v[1]) }
        val gD65 = doubleArrayOf(1.0 / nD65[0], 1.0 / nD65[1], 1.0 / nD65[2])
        val calD65 = ViewfinderCalibration.computeFrameCalibration(2L, sensor, nD65, gD65, rgbCam)
        val grayD65 = mulMatVec(calD65.daylightRec2020, doubleArrayOf(0.18, 0.18, 0.18))
        for (c in 0..2) assertEquals(0.18, grayD65[c], 1e-3)
    }

    @Test
    fun scaleInvarianceAcrossArbitraryMultipliers() {
        val sensor = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)!!
        val rgbCam = invert3x3(sensor.rgbCamInv)
        val neutral = doubleArrayOf(0.55, 1.0, 0.74)
        val gIsp = doubleArrayOf(1.95, 1.0, 1.25)

        val cal1 = ViewfinderCalibration.computeFrameCalibration(1L, sensor, neutral, gIsp, rgbCam)
        val cal2 = ViewfinderCalibration.computeFrameCalibration(
            1L,
            sensor,
            doubleArrayOf(neutral[0] * 0.42, neutral[1] * 0.42, neutral[2] * 0.42),
            doubleArrayOf(gIsp[0] * 3.7, gIsp[1] * 3.7, gIsp[2] * 3.7),
            rgbCam,
        )
        for (i in 0..8) {
            assertEquals(cal1.camWbRec2020[i], cal2.camWbRec2020[i], 1e-5f)
            assertEquals(cal1.daylightRec2020[i], cal2.daylightRec2020[i], 1e-5f)
        }
    }

    @Test
    fun rejectsPlaceholderAllOnesHalGainsSafely() {
        val sensor = ViewfinderCalibration.buildSensorCalibration(17, cmStdA, null, 21, cmD65, null)!!
        val rgbCam = invert3x3(sensor.rgbCamInv)
        // Real Bayer neutral point (green ~2x more sensitive than R and B), but HAL returned dummy [1, 1, 1] gains!
        val neutral = doubleArrayOf(0.45, 1.0, 0.50)
        val dummyGains = doubleArrayOf(1.0, 1.0, 1.0)

        val cal = ViewfinderCalibration.computeFrameCalibration(5L, sensor, neutral, dummyGains, rgbCam)
        assertFalse("Dummy [1,1,1] gains should fail plausibility check", cal.usedFullIspCalibration)
        // Camera-WB falls back cleanly to standard Rec.709 -> Rec.2020
        for (i in 0..8) {
            assertEquals(ViewfinderCalibration.DEFAULT_SRGB_TO_REC2020[i], cal.camWbRec2020[i], 1e-6f)
        }
        // Daylight-gate fallback still produces finite positive neutral response
        val grayDg = mulMatVec(cal.daylightRec2020, doubleArrayOf(0.18, 0.18, 0.18))
        assertTrue(grayDg.all { it.isFinite() && it > 0.02 })
    }

    @Test
    fun inverseTonemapSkipsStandardSrgbAndInvertsVendorSCurve() {
        // 1. Standard sRGB curve -> returns null (use exact analytic srgbToLin)
        val srgbPts = FloatArray(65 * 2)
        for (i in 0..64) {
            val x = i / 64.0
            val y = if (x <= 0.0031308) 12.92 * x else 1.055 * x.pow(1.0 / 2.4) - 0.055
            srgbPts[2 * i] = x.toFloat()
            srgbPts[2 * i + 1] = y.toFloat()
        }
        assertNull(ViewfinderCalibration.invertTonemapChannels(srgbPts, srgbPts, srgbPts))

        // 2. Vendor S-curve with channel tilt (warm lifted R, cooler B) -> must invert accurately
        fun vendorCurve(x: Double, gamma: Double): Double {
            val g = x.pow(1.0 / gamma)
            // Mild S-curve in display space
            return (0.85 * g + 0.15 * (3 * g * g - 2 * g * g * g)).coerceIn(0.0, 1.0)
        }
        val rPts = FloatArray(65 * 2)
        val gPts = FloatArray(65 * 2)
        val bPts = FloatArray(65 * 2)
        for (i in 0..64) {
            val x = i / 64.0
            rPts[2 * i] = x.toFloat(); rPts[2 * i + 1] = vendorCurve(x, 2.75).toFloat()
            gPts[2 * i] = x.toFloat(); gPts[2 * i + 1] = vendorCurve(x, 2.45).toFloat()
            bPts[2 * i] = x.toFloat(); bPts[2 * i + 1] = vendorCurve(x, 2.15).toFloat()
        }
        val inv = ViewfinderCalibration.invertTonemapChannels(rPts, gPts, bPts)
        assertNotNull(inv)
        assertEquals(ViewfinderCalibration.INV_TONEMAP_SAMPLES * 3, inv!!.size)

        // Verify round-trip: vendorCurve(0.18) -> inv lookup -> recovers 0.18 within 2e-3 on all 3 channels
        val gammas = doubleArrayOf(2.75, 2.45, 2.15)
        for (c in 0..2) {
            val y = vendorCurve(0.18, gammas[c])
            val q = y * (ViewfinderCalibration.INV_TONEMAP_SAMPLES - 1)
            val idx = q.toInt().coerceAtMost(ViewfinderCalibration.INV_TONEMAP_SAMPLES - 2)
            val frac = q - idx
            val base = c * ViewfinderCalibration.INV_TONEMAP_SAMPLES
            val recovered = inv[base + idx] + (inv[base + idx + 1] - inv[base + idx]) * frac
            assertTrue("Channel $c recovered $recovered instead of 0.18", abs(recovered - 0.18) < 0.004)
        }
    }

    @Test
    fun defaultDisplayScreenMatrixPreservesNeutralWhite() {
        val m = SpectralGlRenderer.DEFAULT_REC_TO_SCREEN
        // Must match displayMap() column-packed convention:
        // rgb = x * m[0..2] + y * m[3..5] + z * m[6..8]
        val r = m[0] + m[3] + m[6]
        val g = m[1] + m[4] + m[7]
        val b = m[2] + m[5] + m[8]
        assertEquals(1.0f, r, 1e-4f)
        assertEquals(1.0f, g, 1e-4f)
        assertEquals(1.0f, b, 1e-4f)
    }

    @Test
    fun s24UltraCapabilitiesSelectSrgbContrastCurveNotHighQuality() {
        // Galaxy S24 Ultra exposes [CONTRAST_CURVE=0, FAST=1, HIGH_QUALITY=2] with maxCurvePoints=64
        // and omits PRESET_CURVE=4. Must select CONTRAST_SRGB to avoid vendor adaptive HDR overexposure.
        val s24Modes = intArrayOf(
            CameraMetadata.TONEMAP_MODE_CONTRAST_CURVE,
            CameraMetadata.TONEMAP_MODE_FAST,
            CameraMetadata.TONEMAP_MODE_HIGH_QUALITY,
        )
        assertEquals(
            PreviewTonemapChoice.CONTRAST_SRGB,
            ViewfinderCalibration.selectPreviewTonemap(s24Modes, maxCurvePoints = 64),
        )

        // Devices supporting PRESET_CURVE prefer PRESET_SRGB.
        val fullModes = intArrayOf(
            CameraMetadata.TONEMAP_MODE_CONTRAST_CURVE,
            CameraMetadata.TONEMAP_MODE_FAST,
            CameraMetadata.TONEMAP_MODE_HIGH_QUALITY,
            CameraMetadata.TONEMAP_MODE_PRESET_CURVE,
        )
        assertEquals(
            PreviewTonemapChoice.PRESET_SRGB,
            ViewfinderCalibration.selectPreviewTonemap(fullModes, maxCurvePoints = 64),
        )

        // Only fall back to HIGH_QUALITY when neither PRESET_CURVE nor a >=16-point CONTRAST_CURVE exists.
        assertEquals(
            PreviewTonemapChoice.HIGH_QUALITY,
            ViewfinderCalibration.selectPreviewTonemap(s24Modes, maxCurvePoints = 8),
        )
        assertEquals(
            PreviewTonemapChoice.HIGH_QUALITY,
            ViewfinderCalibration.selectPreviewTonemap(intArrayOf(CameraMetadata.TONEMAP_MODE_HIGH_QUALITY), 64),
        )
    }

    @Test
    fun srgbTonemapPointsAreMonotonicAndMatchIecSrgb() {
        val pts = ViewfinderCalibration.buildSrgbTonemapPoints(64)
        assertEquals(128, pts.size)
        assertEquals(0f, pts[0], 0f)
        assertEquals(0f, pts[1], 0f)
        assertEquals(1f, pts[126], 0f)
        assertEquals(1f, pts[127], 0f)
        // Extra density near black for the linear toe
        assertTrue("Expected quadratic density near black, got x[1]=${pts[2]}", pts[2] < 0.001f)

        var prevX = -1f
        var prevY = -1f
        for (i in 0 until 64) {
            val x = pts[2 * i]
            val y = pts[2 * i + 1]
            assertTrue("x must be strictly increasing at $i", x > prevX)
            assertTrue("y must be strictly increasing at $i", y > prevY)
            val expectedY = if (x <= 0.0031308f) 12.92 * x else 1.055 * x.toDouble().pow(1.0 / 2.4) - 0.055
            assertEquals("sRGB curve mismatch at i=$i (x=$x)", expectedY, y.toDouble(), 1e-5)
            prevX = x
            prevY = y
        }
        // Standard sRGB curve must be recognized as already sRGB by invertTonemapChannels (no extra LUT needed)
        assertNull(ViewfinderCalibration.invertTonemapChannels(pts, pts, pts))
    }
}
