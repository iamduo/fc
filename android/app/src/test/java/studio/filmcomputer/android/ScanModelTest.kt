package studio.filmcomputer.android

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import studio.filmcomputer.android.core.ScanColorTreatment
import studio.filmcomputer.android.core.ScanControl
import studio.filmcomputer.android.core.ScanDetailPreset
import studio.filmcomputer.android.core.ScanFinish
import studio.filmcomputer.android.core.ScanMath
import studio.filmcomputer.android.core.ScanToneProfile

class ScanModelTest {
    @Test
    fun controlsAndRendererOrderMatchNative() {
        val identity = ScanFinish()
        assertTrue(identity.isIdentity)
        assertTrue(ScanFinish(sharpenRadius = 3.0, feather = 0.2).isIdentity)
        assertFalse(ScanFinish(chromaSmooth = 1.0).isIdentity)
        val expectedOrder = listOf(
            "exposure", "midtones", "contrast", "shadows", "highlights", "black_clip", "white_clip",
            "blacks", "whites", "shadow_rolloff", "highlight_rolloff", "warmth", "tint", "saturation",
            "shadows_warmth", "shadows_tint", "midtones_warmth", "midtones_tint", "highlights_warmth",
            "highlights_tint", "shadow_end", "highlight_start", "feather", "sharpen_amount",
            "sharpen_radius", "sharpen_threshold", "grain_smooth", "chroma_smooth",
        )
        assertEquals(expectedOrder, ScanControl.entries.map { it.id })
        assertArrayEquals(floatArrayOf(
            0f, 0f, 0f, 0f, 0f, 0f, 100f, 0f, 100f, 0f, 0f,
            0f, 0f, 100f, 0f, 0f, 0f, 0f, 0f, 0f, .30f, .70f, .15f,
            0f, 1.2f, .02f, 0f, 0f,
        ), identity.params(), 0f)
        for (c in ScanControl.entries) {
            assertEquals(c.resetValue, identity.value(c), 0.0)
            assertEquals(c.resetValue, c.clamp(Double.NaN), 0.0)
            assertEquals(c.low, identity.with(c, c.low - 1).value(c), 1e-9)
            assertEquals(c.high, identity.with(c, c.high + 1).value(c), 1e-9)
            val sample = if (c.resetValue == c.high) c.low else c.high
            val expected = identity.params().also { it[c.ordinal] = sample.toFloat() }
            assertArrayEquals(c.id, expected, identity.with(c, sample).params(), 1e-6f)
            for (center in listOf(c.low, c.high)) {
                val stops = c.stops(center, identity)
                assertEquals(5, stops.size)
                assertTrue(stops.all { it in c.low..c.high })
                assertTrue(stops.zipWithNext().all { (left, right) -> right > left })
            }
        }
    }

    @Test
    fun sweepUsesNativeSnappingAndKeepsZonesSeparated() {
        assertEquals(-0.01, ScanControl.EXPOSURE.clamp(-0.005), 0.0)
        assertEquals("+0.50 EV", ScanControl.EXPOSURE.format(0.5))
        assertEquals("100%", ScanControl.SATURATION.format(100.0))
        assertEquals("1.2 px", ScanControl.SHARPEN_RADIUS.format(1.2))
        val high = ScanFinish(highlightStart = 0.40)
        val low = ScanFinish(shadowEnd = 0.60)
        assertEquals(0.35, high.with(ScanControl.SHADOW_END, 0.60).shadowEnd, 1e-9)
        assertEquals(0.65, low.with(ScanControl.HIGHLIGHT_START, 0.40).highlightStart, 1e-9)
        assertEquals(0.35, ScanControl.SHADOW_END.stops(0.60, high).last(), 1e-9)
        assertEquals(0.65, ScanControl.HIGHLIGHT_START.stops(0.40, low).first(), 1e-9)
        assertEquals(listOf(1.0, 1.5, 2.0, 2.5, 3.0), ScanControl.EXPOSURE.stops(3.0))
    }

    @Test
    fun profilesOnlyAffectTheirOwnControls() {
        val base = ScanFinish(exposure = 0.25, contrast = 12.0, warmth = 0.3, grainSmooth = 8.0)
        assertEquals(base, ScanToneProfile.SOFT.apply(base, 0.0))
        val half = ScanToneProfile.SOFT.apply(base, 0.5)
        assertEquals(base.copy(contrast = -3.0, shadows = 8.0, highlights = -9.0,
            shadowRolloff = 12.0, highlightRolloff = 16.0), half)
        val warm = ScanColorTreatment.WARM_PORTRAIT.apply(half)
        assertEquals(half.copy(warmth = 0.06, tint = 0.02, saturation = 104.0,
            midtonesWarmth = 0.04, shadowsWarmth = -0.03), warm)
        val crisp = ScanDetailPreset.CRISP.apply(warm)
        assertEquals(warm.copy(sharpenAmount = 58.0, sharpenThreshold = 0.015,
            grainSmooth = 10.0, chromaSmooth = 20.0), crisp)
        assertEquals(crisp.resetDetail(), ScanDetailPreset.OFF.apply(crisp))
        assertTrue(crisp.resetColor().resetTone().resetDetail().isIdentity)
        assertEquals(base.copy(blackClip = 2.0, whites = 96.0, highlights = 10.0,
            highlightRolloff = 33.0), base.withFadeGlow(-50.0, 50.0))
    }

    @Test
    fun curveAndZoneWeightsUseLinearLight() {
        val f = ScanFinish()
        assertEquals(1.5, ScanMath.evalToneCurve(1.5, f), 1e-9)
        assertEquals(0.5, ScanMath.evalToneCurve(0.25, f.copy(midtones = 100.0)), 1e-9)
        assertEquals(0.18, ScanMath.evalToneCurve(0.18, f.copy(contrast = 100.0)), 1e-9)
        assertEquals(0.5, ScanMath.tonalWeights(0.09, f).first, 1e-9)
        assertEquals(0.5, ScanMath.tonalWeights(0.49, f).third, 1e-9)
    }
}
