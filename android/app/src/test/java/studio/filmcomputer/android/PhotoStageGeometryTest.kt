package studio.filmcomputer.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import studio.filmcomputer.android.ui.PhotoStageGeometry
import studio.filmcomputer.android.ui.StageTransform

class PhotoStageGeometryTest {
    @Test
    fun canSwipeOnlyWithMultiplePhotosUnzoomedAndOutsideCompareOrPinch() {
        assertTrue(PhotoStageGeometry.canSwipePages(pageCount = 3, scale = 1f, compareMode = 0, isPinching = false))
        assertTrue(PhotoStageGeometry.canSwipePages(pageCount = 2, scale = 1.005f, compareMode = 0, isPinching = false))

        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 1, scale = 1f, compareMode = 0, isPinching = false))
        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 0, scale = 1f, compareMode = 0, isPinching = false))
        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 3, scale = 1.5f, compareMode = 0, isPinching = false))
        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 3, scale = 1f, compareMode = 1, isPinching = false))
        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 3, scale = 1f, compareMode = 2, isPinching = false))
        assertFalse(PhotoStageGeometry.canSwipePages(pageCount = 3, scale = 1f, compareMode = 0, isPinching = true))
    }

    @Test
    fun panoramicXpanStaysVerticallyCenteredUntilTallEnoughToOverflow() {
        // 65:24 XPan inside a 1000x1600 portrait stage fits at 1000x369.23 px.
        val (maxX2, maxY2) = PhotoStageGeometry.maxPanBounds(
            scale = 2f,
            stageW = 1000f,
            stageH = 1600f,
            imageW = 2600f,
            imageH = 960f,
        )
        assertEquals(500f, maxX2, 1e-3f)
        assertEquals(0f, maxY2, 1e-3f)

        // At 6x zoom, scaled height = 2215.38 > 1600, so vertical pan unlocks cleanly.
        val (maxX6, maxY6) = PhotoStageGeometry.maxPanBounds(
            scale = 6f,
            stageW = 1000f,
            stageH = 1600f,
            imageW = 2600f,
            imageH = 960f,
        )
        assertEquals(2500f, maxX6, 1e-3f)
        assertTrue(maxY6 > 300f)
    }

    @Test
    fun pinchZoomPreservesCentroidAndAccumulatesSmallHighRefreshSteps() {
        // Simulate 120Hz gradual pinch from 1x where each frame changes scale by +0.5%.
        var t = StageTransform()
        repeat(20) {
            t = PhotoStageGeometry.applyTransform(
                current = t,
                zoomChange = 1.005f,
                panX = 0f,
                panY = 0f,
                centroidX = 750f,
                centroidY = 500f,
                stageW = 1000f,
                stageH = 1000f,
                imageW = 1000f,
                imageH = 1000f,
            )
        }
        assertTrue("Expected gradual pinch to escape 1.01x, got ${t.scale}", t.isZoomed)

        // Verify exact focal-point preservation on a direct 3x pinch at (750, 400).
        val focused = PhotoStageGeometry.applyTransform(
            current = StageTransform(),
            zoomChange = 3f,
            panX = 0f,
            panY = 0f,
            centroidX = 750f,
            centroidY = 400f,
            stageW = 1000f,
            stageH = 1000f,
            imageW = 1000f,
            imageH = 1000f,
        )
        assertEquals(3f, focused.scale, 1e-4f)
        assertEquals(-500f, focused.offsetX, 1e-3f)
        assertEquals(200f, focused.offsetY, 1e-3f)
    }

    @Test
    fun panClampsToImageEdgesAndDoubleTapTogglesCleanly() {
        val zoomed = PhotoStageGeometry.toggleDoubleTap(
            current = StageTransform(),
            tapX = 950f,
            tapY = 500f,
            stageW = 1000f,
            stageH = 1000f,
            imageW = 1000f,
            imageH = 1000f,
        )
        assertEquals(PhotoStageGeometry.DOUBLE_TAP_ZOOM, zoomed.scale, 1e-4f)
        assertEquals(-900f, zoomed.offsetX, 1e-3f)
        assertEquals(0f, zoomed.offsetY, 1e-3f)

        val overPanned = PhotoStageGeometry.applyPan(
            current = zoomed,
            panX = -5000f,
            panY = 5000f,
            stageW = 1000f,
            stageH = 1000f,
            imageW = 1000f,
            imageH = 1000f,
        )
        assertEquals(-1000f, overPanned.offsetX, 1e-3f)
        assertEquals(1000f, overPanned.offsetY, 1e-3f)

        val reset = PhotoStageGeometry.toggleDoubleTap(
            current = overPanned,
            tapX = 500f,
            tapY = 500f,
            stageW = 1000f,
            stageH = 1000f,
            imageW = 1000f,
            imageH = 1000f,
        )
        assertEquals(StageTransform(), reset)
    }

    @Test
    fun resolveScopeFiltersDeletedDeduplicatesAndPreservesActiveFrame() {
        val existing = setOf("a", "b", "c")
        assertEquals(
            listOf("a", "b", "c"),
            PhotoStageGeometry.resolveScope("b", listOf("a", "deleted", "b", "a", "c"), existing),
        )
        assertEquals(
            listOf("b"),
            PhotoStageGeometry.resolveScope("b", emptyList(), existing),
        )
        assertEquals(
            listOf("b"),
            PhotoStageGeometry.resolveScope("b", listOf("a", "c"), existing),
        )
    }

    @Test
    fun neighborIdsPrioritizeNextBeforePreviousAndHandleEdges() {
        val scope = listOf("a", "b", "c", "d")
        assertEquals(listOf("b"), PhotoStageGeometry.neighborIds("a", scope))
        assertEquals(listOf("c", "a"), PhotoStageGeometry.neighborIds("b", scope))
        assertEquals(listOf("c"), PhotoStageGeometry.neighborIds("d", scope))
        assertEquals(emptyList<String>(), PhotoStageGeometry.neighborIds("a", listOf("a")))
        assertEquals(emptyList<String>(), PhotoStageGeometry.neighborIds("missing", scope))
    }
}
