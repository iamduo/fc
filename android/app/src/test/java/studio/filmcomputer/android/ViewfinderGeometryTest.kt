package studio.filmcomputer.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import studio.filmcomputer.android.camera.ViewfinderGeometry
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.PixelRect

class ViewfinderGeometryTest {
    private fun camera(display: Int, sensor: Int = 90) =
        ViewfinderGeometry(1440, 1080, sensor, display)

    @Test
    fun landscapeTurnsFillTheSameViewportWithOppositeOrientations() {
        val left = camera(90)
        val right = camera(270)
        assertEquals(0, left.previewRotation)
        assertEquals(180, right.previewRotation)
        assertEquals(0, left.captureRotation(270))
        assertEquals(180, right.captureRotation(90))
        assertEquals(PixelRect(40, 0, 480, 360), left.viewport(560, 360))
        assertEquals(left.viewport(560, 360), right.viewport(560, 360))
        assertEquals(PixelRect(0, 40, 360, 480), camera(0).viewport(360, 560))
    }

    @Test
    fun beforeTheFirstOrientationEventUseTheCurrentDisplay() {
        for (sensor in listOf(0, 90, 180, 270)) {
            for (display in listOf(0, 90, 180, 270)) {
                val g = camera(display, sensor)
                assertEquals(g.previewRotation, g.captureRotation(null))
                assertEquals(g.previewRotation, g.captureRotation((360 - display) % 360))
            }
        }
    }

    @Test
    fun lockedPortraitXpanUsesTheLongEdgeWhenShootingSideways() {
        val g = camera(0)
        val portrait = g.mask(CameraAspect.XPAN_65_24, g.captureRotation(0))
        assertEquals(1.0, portrait.w, 1e-9)
        assertEquals(65.0 / 24, 1080 * portrait.w / (1440 * portrait.h), 1e-9)
        for (device in listOf(90, 270)) {
            val horizontal = g.mask(CameraAspect.XPAN_65_24, g.captureRotation(device))
            assertEquals(1.0, horizontal.h, 1e-9)
            assertEquals(65.0 / 24, 1440 * horizontal.h / (1080 * horizontal.w), 1e-9)
        }
    }

    @Test
    fun framingMatchesDevelopedCropWithAndWithoutRotationLock() {
        for (display in listOf(0, 90, 180, 270)) {
            val g = camera(display)
            for (device in listOf(0, 90, 180, 270)) {
                val portrait = device % 180 == 0
                val sideways = display % 180 != device % 180
                for (aspect in CameraAspect.entries) {
                    val photo = Framing.fromList(Framing.cameraShotCrop(
                        if (portrait) 3000 else 4000, if (portrait) 4000 else 3000, aspect,
                    ))
                    val guide = g.mask(aspect, g.captureRotation(device))
                    assertEquals(photo.x, if (sideways) guide.y else guide.x, 1e-9)
                    assertEquals(photo.y, if (sideways) guide.x else guide.y, 1e-9)
                    assertEquals(photo.w, if (sideways) guide.h else guide.w, 1e-9)
                    assertEquals(photo.h, if (sideways) guide.w else guide.h, 1e-9)
                }
            }
        }
    }

    @Test
    fun focusInvertsAllFourDisplayTurnsAndIgnoresBlackBars() {
        val expected = mapOf(
            0 to (0.5f to 0.75f),
            90 to (0.25f to 0.5f),
            180 to (0.5f to 0.25f),
            270 to (0.75f to 0.5f),
        )
        for ((display, sensorPoint) in expected) {
            val g = camera(display)
            val bounds = g.viewport(480, 480)
            assertEquals(sensorPoint, g.focusPoint(bounds, bounds.x + bounds.w * 0.25f, 240f))
            assertNull(g.focusPoint(bounds, 5f, 5f))
        }
        val reverseSensor = camera(90, sensor = 270)
        assertEquals(1f to 1f, reverseSensor.focusPoint(reverseSensor.viewport(480, 360), 0f, 0f))
    }
}
