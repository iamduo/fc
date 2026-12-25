package studio.filmcomputer.android.camera

import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.NormRect
import studio.filmcomputer.android.core.PixelRect
import kotlin.math.min
import kotlin.math.roundToInt

/** Back camera. Display rotation is counterclockwise, OrientationEventListener is clockwise. */
internal data class ViewfinderGeometry(
    val width: Int,
    val height: Int,
    val sensorDegrees: Int,
    val displayDegrees: Int,
) {
    val previewRotation = (sensorDegrees - displayDegrees + 360) % 360
    private val previewWidth = if (previewRotation % 180 == 0) width else height
    private val previewHeight = if (previewRotation % 180 == 0) height else width

    fun captureRotation(deviceDegrees: Int?): Int =
        if (deviceDegrees == null) previewRotation else (sensorDegrees + deviceDegrees) % 360

    fun viewport(viewWidth: Int, viewHeight: Int): PixelRect {
        val scale = min(viewWidth.toDouble() / previewWidth, viewHeight.toDouble() / previewHeight)
        val w = (previewWidth * scale).roundToInt().coerceAtLeast(1)
        val h = (previewHeight * scale).roundToInt().coerceAtLeast(1)
        return PixelRect((viewWidth - w) / 2, (viewHeight - h) / 2, w, h)
    }

    // Crop in the upright photo's axes first. Rotation lock can leave those axes
    // sideways on the display, especially for the always-wide 65:24 frame.
    fun mask(aspect: CameraAspect, captureRotation: Int): NormRect {
        val sideways = captureRotation % 180 != previewRotation % 180
        val w = if (sideways) previewHeight else previewWidth
        val h = if (sideways) previewWidth else previewHeight
        val crop = Framing.fromList(Framing.cameraShotCrop(w, h, aspect))
        return if (sideways) NormRect(crop.y, crop.x, crop.h, crop.w) else crop
    }

    fun focusPoint(viewport: PixelRect, x: Float, y: Float): Pair<Float, Float>? {
        val u = (x - viewport.x) / viewport.w
        val v = (y - viewport.y) / viewport.h
        if (u !in 0f..1f || v !in 0f..1f) return null
        return when (previewRotation) {
            90 -> v to 1f - u
            180 -> 1f - u to 1f - v
            270 -> 1f - v to u
            else -> u to v
        }
    }
}
