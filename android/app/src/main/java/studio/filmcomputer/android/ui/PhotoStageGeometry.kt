package studio.filmcomputer.android.ui

import kotlin.math.max
import kotlin.math.min

internal data class StageTransform(
    val scale: Float = 1f,
    val offsetX: Float = 0f,
    val offsetY: Float = 0f,
) {
    val isZoomed: Boolean get() = scale > PhotoStageGeometry.ZOOM_EPSILON
}

internal object PhotoStageGeometry {
    const val MIN_ZOOM = 1f
    const val MAX_ZOOM = 32f
    const val ZOOM_EPSILON = 1.01f
    const val DOUBLE_TAP_ZOOM = 3f

    fun canSwipePages(
        pageCount: Int,
        scale: Float,
        compareMode: Int,
        isPinching: Boolean,
    ): Boolean = pageCount > 1 && compareMode == 0 && scale <= ZOOM_EPSILON && !isPinching

    fun maxPanBounds(
        scale: Float,
        stageW: Float,
        stageH: Float,
        imageW: Float,
        imageH: Float,
    ): Pair<Float, Float> {
        if (scale <= MIN_ZOOM || stageW <= 0f || stageH <= 0f) return 0f to 0f
        val srcW = if (imageW > 0f) imageW else stageW
        val srcH = if (imageH > 0f) imageH else stageH
        val fitScale = min(stageW / srcW, stageH / srcH)
        val fittedW = srcW * fitScale
        val fittedH = srcH * fitScale
        val maxX = max(0f, (fittedW * scale - stageW) * 0.5f)
        val maxY = max(0f, (fittedH * scale - stageH) * 0.5f)
        return maxX to maxY
    }

    fun clampOffset(
        offsetX: Float,
        offsetY: Float,
        scale: Float,
        stageW: Float,
        stageH: Float,
        imageW: Float,
        imageH: Float,
    ): Pair<Float, Float> {
        val (maxX, maxY) = maxPanBounds(scale, stageW, stageH, imageW, imageH)
        return offsetX.coerceIn(-maxX, maxX) to offsetY.coerceIn(-maxY, maxY)
    }

    fun applyTransform(
        current: StageTransform,
        zoomChange: Float,
        panX: Float,
        panY: Float,
        centroidX: Float,
        centroidY: Float,
        stageW: Float,
        stageH: Float,
        imageW: Float,
        imageH: Float,
    ): StageTransform {
        val nextScale = (current.scale * zoomChange).coerceIn(MIN_ZOOM, MAX_ZOOM)
        if (nextScale <= MIN_ZOOM) return StageTransform()
        val ratio = nextScale / current.scale.coerceAtLeast(MIN_ZOOM)
        val cx = centroidX - stageW * 0.5f
        val cy = centroidY - stageH * 0.5f
        val rawX = cx + (current.offsetX - cx) * ratio + panX
        val rawY = cy + (current.offsetY - cy) * ratio + panY
        val (clampedX, clampedY) = clampOffset(rawX, rawY, nextScale, stageW, stageH, imageW, imageH)
        return StageTransform(nextScale, clampedX, clampedY)
    }

    fun applyPan(
        current: StageTransform,
        panX: Float,
        panY: Float,
        stageW: Float,
        stageH: Float,
        imageW: Float,
        imageH: Float,
    ): StageTransform {
        if (!current.isZoomed) return StageTransform()
        val (clampedX, clampedY) = clampOffset(
            current.offsetX + panX,
            current.offsetY + panY,
            current.scale,
            stageW,
            stageH,
            imageW,
            imageH,
        )
        return current.copy(offsetX = clampedX, offsetY = clampedY)
    }

    fun toggleDoubleTap(
        current: StageTransform,
        tapX: Float,
        tapY: Float,
        stageW: Float,
        stageH: Float,
        imageW: Float,
        imageH: Float,
    ): StageTransform {
        if (current.scale > 1.05f) return StageTransform()
        return applyTransform(
            current = StageTransform(),
            zoomChange = DOUBLE_TAP_ZOOM,
            panX = 0f,
            panY = 0f,
            centroidX = tapX,
            centroidY = tapY,
            stageW = stageW,
            stageH = stageH,
            imageW = imageW,
            imageH = imageH,
        )
    }

    fun resolveScope(
        frameId: String,
        scopeIds: List<String>,
        existingFrameIds: Set<String>,
    ): List<String> {
        val valid = scopeIds.filter { it in existingFrameIds }.distinct()
        return when {
            frameId in valid -> valid
            frameId in existingFrameIds -> listOf(frameId)
            else -> valid
        }
    }

    fun neighborIds(frameId: String, scopeIds: List<String>): List<String> {
        val pos = scopeIds.indexOf(frameId)
        if (pos < 0) return emptyList()
        return buildList(2) {
            if (pos + 1 < scopeIds.size) add(scopeIds[pos + 1])
            if (pos - 1 >= 0) add(scopeIds[pos - 1])
        }
    }
}
