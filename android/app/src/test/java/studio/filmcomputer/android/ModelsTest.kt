package studio.filmcomputer.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.VirtualStock
import kotlin.math.abs

class ModelsTest {
    @Test
    fun framing65x24On4x3Landscape() {
        val crop = Framing.cropForAspect(4000, 3000, CameraAspect.XPAN_65_24.ratio)
        assertNotNull(crop)
        val px = Framing.pixels(crop, 4000, 3000)
        assertEquals(4000, px.w)
        val actualRatio = px.w.toDouble() / px.h.toDouble()
        assertTrue("Expected ~2.708, got $actualRatio", abs(actualRatio - 65.0 / 24.0) < 0.01)
    }

    @Test
    fun framing4x3On4x3IsFull() {
        val crop = Framing.cropForAspect(4000, 3000, CameraAspect.FOUR_THREE.ratio)
        assertNull(crop)
    }

    @Test
    fun framing65x24On4x3PortraitIsHorizontalStrip() {
        val crop = Framing.cropForAspect(3000, 4000, CameraAspect.XPAN_65_24.ratio)
        assertNotNull(crop)
        val px = Framing.pixels(crop, 3000, 4000)
        assertEquals(3000, px.w)
        assertTrue(px.h < px.w)
    }

    @Test
    fun controlSlidingWindowMatchesIPad() {
        val stops0 = Control.EXPOSURE.stops(0.0, 0.0)
        assertEquals(listOf(-1.0, -0.5, 0.0, 0.5, 1.0), stops0)
        val shifted = Control.EXPOSURE.alignCenter(0.0, 1.0)
        assertEquals(0.5, shifted, 1e-9)
        val stopsShifted = Control.EXPOSURE.stops(shifted, 1.0)
        assertEquals(listOf(-0.5, 0.0, 0.5, 1.0, 1.5), stopsShifted)
    }

    @Test
    fun virtualStockFingerprintDeterministic() {
        val vs1 = VirtualStock("Test", "negative", "r1", "rend", "t1", mapOf("r.contrast" to 10.0, "b.peak" to -5.5))
        val vs2 = VirtualStock("Test", "negative", "r1", "rend", "t1", mapOf("b.peak" to -5.5, "r.contrast" to 10.0))
        assertEquals(vs1.fingerprint, vs2.fingerprint)
        assertEquals(64, vs1.fingerprint.length)
    }
}
