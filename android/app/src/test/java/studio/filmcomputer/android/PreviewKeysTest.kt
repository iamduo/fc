package studio.filmcomputer.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test
import studio.filmcomputer.android.core.Catalog
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.DevelopStripKey
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.Finish
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.IntentMode
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.MeterCacheKey
import studio.filmcomputer.android.core.RAWExposure
import studio.filmcomputer.android.core.ScanControl
import studio.filmcomputer.android.core.ScanFinish
import studio.filmcomputer.android.core.ScanStripKey
import studio.filmcomputer.android.core.Stock

class PreviewKeysTest {
    private val portra = Stock(
        id = "negative",
        name = "Portra 400",
        family = "Negative",
        model = "m",
        fast = "f",
        revision = "v1",
        defaultPaper = "endura",
        axes = null,
        baseline = null,
        areaModel = null,
        areaRevision = null,
        grainModel = null,
        grainRevision = null,
        grainScale = null,
        fidelityModel = "nf-m",
        fidelityFast = "nf-f",
        fidelityRevision = "nf-v1",
    )

    private val neutral = Stock(
        id = "neutral",
        name = "Neutral",
        family = "Digital",
        model = "m",
        fast = "f",
        revision = "v1",
        axes = null,
        baseline = null,
        areaModel = null,
        areaRevision = null,
        grainModel = null,
        grainRevision = null,
        grainScale = null,
    )

    private val catalog = Catalog(
        stocks = listOf(portra, neutral),
        raw = setOf("dng"),
        compatible = emptyList(),
        lenses = listOf(LensFilter.WARM),
        lensModel = "",
        balanceModel = "",
        paperModels = mapOf(
            "endura" to "p-endura",
            "kodak_2383" to "p-2383",
        ),
        inputVersion = "",
        transform = "",
        cameraProfiles = mapOf("dng/samsung/sm-s928n" to 1.75),
    )

    @Test
    fun meterCacheKeyStableAcrossUnlockedExposureAndOpticalSlides() {
        val jpeg = Frame("f1", "IMG_0001", "original.jpg", 4000, 3000, 0.0, 0L)
        val base = Edit(index = 0, assisted = true)
        val k0 = MeterCacheKey.from(jpeg, base, catalog)

        // Sliding unlocked film EV, print EV, warmth, tint, grain, halation, lens filter, crop, or Finish scan
        // must NOT invalidate the meter cache.
        val dragged = base.copy(
            manual = mapOf(
                Control.EXPOSURE to 0.75,
                Control.PAPER to -0.35,
                Control.WARMTH to 0.18,
                Control.TINT to -0.10,
            ),
            finish = Finish(grain = 1.5, halation = 0.8, diffusion = 0.4),
            lensFilter = LensFilter.WARM,
            crop = listOf(0.1, 0.1, 0.8, 0.8),
            scans = mapOf("endura" to ScanFinish(exposure = 0.4, contrast = 15.0)),
        )
        assertEquals(k0, MeterCacheKey.from(jpeg, dragged, catalog))

        // Locking a control and changing its value MUST invalidate the meter cache.
        val locked1 = base.copy(pins = setOf(Control.EXPOSURE), manual = mapOf(Control.EXPOSURE to 0.25))
        val locked2 = base.copy(pins = setOf(Control.EXPOSURE), manual = mapOf(Control.EXPOSURE to 0.50))
        assertNotEquals(k0, MeterCacheKey.from(jpeg, locked1, catalog))
        assertNotEquals(MeterCacheKey.from(jpeg, locked1, catalog), MeterCacheKey.from(jpeg, locked2, catalog))

        // Changing intent, paper, or subject MUST invalidate the meter cache.
        assertNotEquals(k0, MeterCacheKey.from(jpeg, base.copy(intent = IntentMode.HIGH_KEY), catalog))
        assertNotEquals(k0, MeterCacheKey.from(jpeg, base.copy(paper = "kodak_2383"), catalog))
        assertNotEquals(k0, MeterCacheKey.from(jpeg, base.copy(subject = listOf(0.2, 0.2, 0.3, 0.3)), catalog))

        // Neutral or unassisted edits bypass meter caching.
        assertNull(MeterCacheKey.from(jpeg, base.copy(assisted = false), catalog))
        assertNull(MeterCacheKey.from(jpeg, base.copy(index = 1), catalog))

        // RAW exposure mode change MUST invalidate the meter cache.
        val dng = Frame("f2", "RAW_0001", "original.dng", 4000, 3000, 1.75, 0L, cameraModel = "samsung/SM-S928N", dngBaselineEV = 0.0)
        val rawCam = Edit(index = 0, assisted = true, rawExposure = RAWExposure.CAMERA)
        val rawLin = Edit(index = 0, assisted = true, rawExposure = RAWExposure.LINEAR)
        assertNotEquals(MeterCacheKey.from(dng, rawCam, catalog), MeterCacheKey.from(dng, rawLin, catalog))
    }

    @Test
    fun developStripKeyReusesTilesInsideActiveStopWindow() {
        val stops = listOf(-1.0, -0.5, 0.0, 0.5, 1.0)
        val decision = Decision(delta = mapOf(Control.EXPOSURE.id to 0.1))
        val e0 = Edit(index = 0, manual = emptyMap())
        val e1 = e0.copy(manual = mapOf(Control.EXPOSURE to 0.35))
        val e2 = e0.copy(manual = mapOf(Control.EXPOSURE to -0.82))

        val k0 = DevelopStripKey.from("f1", e0, Control.EXPOSURE, stops, decision)
        val k1 = DevelopStripKey.from("f1", e1, Control.EXPOSURE, stops, decision)
        val k2 = DevelopStripKey.from("f1", e2, Control.EXPOSURE, stops, decision)
        assertEquals(k0, k1)
        assertEquals(k0, k2)

        // Changing a non-active axis, stop window, lens filter, or decision MUST invalidate strip key.
        val otherAxis = e1.copy(manual = e1.manual + (Control.WARMTH to 0.2))
        assertNotEquals(k0, DevelopStripKey.from("f1", otherAxis, Control.EXPOSURE, stops, decision))
        assertNotEquals(k0, DevelopStripKey.from("f1", e1, Control.EXPOSURE, listOf(-0.5, 0.0, 0.5, 1.0, 1.5), decision))
        assertNotEquals(k0, DevelopStripKey.from("f1", e1.copy(lensFilter = LensFilter.WARM), Control.EXPOSURE, stops, decision))
        assertNotEquals(k0, DevelopStripKey.from("f1", e1, Control.EXPOSURE, stops, Decision(delta = mapOf(Control.EXPOSURE.id to 0.3))))
    }

    @Test
    fun scanStripKeyReusesTilesInsideActiveControlWindow() {
        val stops = listOf(-1.0, -0.5, 0.0, 0.5, 1.0)
        val decision = Decision()
        val draft = Edit(index = 0)
        val f0 = ScanFinish(exposure = 0.0, contrast = 10.0)
        val f1 = ScanFinish(exposure = 0.42, contrast = 10.0)
        val f2 = ScanFinish(exposure = 0.42, contrast = 22.0)

        fun apply(s: ScanFinish): Edit = draft.copy(scans = mapOf("endura" to s))

        val k0 = ScanStripKey.from("f1", draft, f0, ScanControl.EXPOSURE, stops, decision, ::apply)
        val k1 = ScanStripKey.from("f1", draft, f1, ScanControl.EXPOSURE, stops, decision, ::apply)
        val k2 = ScanStripKey.from("f1", draft, f2, ScanControl.EXPOSURE, stops, decision, ::apply)
        assertEquals(k0, k1)
        assertNotEquals(k0, k2)
    }
}
