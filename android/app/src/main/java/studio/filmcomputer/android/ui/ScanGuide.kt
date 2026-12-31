package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

private val scanSteps = listOf(
    "Start in Develop" to
        "Tap the stock name for Film settings. Set Film Exposure. For negatives, tap the medium beside it to open Output. For slides, tap Advanced Film Calibration to adjust Warmth or Tint. Tap Film Exposure to return.",
    "Choose an output" to
        "Tap the output name below the ruler for paper, a cinema print, a direct or drum scan or Compare 5. Higher Print Exposure makes a darker print. For slides, tap the Lightbox or Lab Scan proof. Export now or tap Finish.",
    "Set the tone" to
        "Digital Exposure adjusts the rendered image. Sweep across the five crops. Lift on a crop to keep it or slide off to cancel. Tap a value for precise entry.",
    "Balance the color" to
        "In Color, tap Sample neutral and touch a gray area in the photograph. Try half the correction to keep some warmth in a sunset.",
    "Check fine detail" to
        "In Detail, tap 1:1 to check sharpening on an edge. Use Pin 2nd to compare grain in a smooth area. Tap Fit to see the whole frame.",
    "Inspect the result" to
        "Use the loupe and histogram to judge texture and brightness. Turn on Clipping to locate lost shadow or highlight detail. Overlays stay out of the export.",
    "Save a proof and apply" to
        "Drag the Wipe divider to compare the draft with the original output. Open Proofs in the header or ⋯ to save a version. Tap Apply, then export.",
)

@Composable
fun ScanGuide(onDismiss: () -> Unit) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(12.dp)
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier
                .padding(12.dp)
                .widthIn(max = 620.dp)
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .border(1.dp, palette.lineStrong, shape),
            shape = shape,
            color = palette.rail,
            contentColor = palette.ink,
        ) {
            Column(Modifier.padding(horizontal = 18.dp)) {
                Column(Modifier.padding(top = 12.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    OpticalSectionHeader("01", "Optical workflow", "${scanSteps.size} STEPS")
                    PanelHeading("Finish guide", "DEVELOP · OUTPUT · FINISH") {
                        TextButton(onClick = onDismiss, modifier = Modifier.testTag("scan-guide-done")) {
                            Text("Done", color = palette.signal)
                        }
                    }
                }
                HairlineDivider()
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    scanSteps.forEachIndexed { index, (title, body) ->
                        if (index > 0) HairlineDivider()
                        Row(
                            Modifier.fillMaxWidth().padding(vertical = 18.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            ScanDiagram(index, Modifier.fillMaxWidth(0.24f).aspectRatio(1.3f))
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Row(
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    modifier = Modifier.semantics(mergeDescendants = true) { heading() },
                                ) {
                                    Text("0" + (index + 1), color = palette.signal, style = MaterialTheme.typography.labelMedium)
                                    Text(title, style = MaterialTheme.typography.titleMedium, color = palette.ink)
                                }
                                Text(body, style = MaterialTheme.typography.bodyMedium, color = palette.ink2, lineHeight = 20.sp)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ScanDiagram(index: Int, modifier: Modifier) {
    val palette = LocalOpticalPalette.current
    val mark = palette.wellSignal
    Canvas(
        modifier
            .background(palette.well, RoundedCornerShape(7.dp))
            .border(1.dp, if (palette.isLight) palette.lineStrong else palette.line, RoundedCornerShape(7.dp))
            .padding(6.dp),
    ) {
        val w = size.width
        val h = size.height
        fun landscape(x: Float, y: Float, width: Float, height: Float, sky: Color) {
            val brush = Brush.verticalGradient(listOf(sky, DarkroomPalette.curveAmber), y, y + height)
            drawRect(brush, Offset(x, y), Size(width, height))
            drawCircle(Color.White, width.coerceAtMost(height) * 0.09f, Offset(x + width * 0.73f, y + height * 0.3f))
            val ridge = Path().apply {
                moveTo(x, y + height * 0.7f)
                lineTo(x + width * 0.34f, y + height * 0.18f)
                lineTo(x + width * 0.7f, y + height * 0.76f)
                lineTo(x + width, y + height * 0.55f)
                lineTo(x + width, y + height)
                lineTo(x, y + height)
                close()
            }
            drawPath(ridge, Color(0xFF344355))
        }
        val line = 1.5.dp.toPx()
        when (index) {
            0 -> {
                landscape(0f, 0f, w * 0.64f, h, DarkroomPalette.curveBlue)
                repeat(3) { row ->
                    val y = h * (row + 1) / 4
                    drawLine(DarkroomPalette.ink2, Offset(w * 0.72f, y), Offset(w, y), line)
                    drawCircle(mark, w * 0.043f, Offset(w * (if (row == 1) 0.8f else 0.92f), y))
                }
            }
            1 -> {
                val skies = listOf(DarkroomPalette.curveBlue, Color(0xFF559FA0), Color(0xFFA685C8), DarkroomPalette.ink2)
                skies.forEachIndexed { i, sky ->
                    landscape(w * 0.53f * (i % 2), h * 0.54f * (i / 2), w * 0.47f, h * 0.46f, sky)
                }
                drawRect(mark, size = Size(w * 0.47f, h * 0.46f), style = Stroke(line))
            }
            2 -> repeat(5) { i ->
                val x = i * w * 0.205f
                landscape(x, h * 0.13f, w * 0.18f, h * 0.74f, DarkroomPalette.curveBlue)
                val tint = if (i > 2) Color.White else Color.Black
                drawRect(tint.copy(alpha = kotlin.math.abs(i - 2) * 0.2f), Offset(x, h * 0.13f), Size(w * 0.18f, h * 0.74f))
                if (i == 2) drawLine(mark, Offset(x, h), Offset(x + w * 0.18f, h), line)
            }
            3 -> {
                val bands = listOf(
                    listOf(DarkroomPalette.curveBlue, DarkroomPalette.curveAmber),
                    listOf(DarkroomPalette.curveGreen, Color(0xFFD78ED6)),
                )
                bands.forEachIndexed { i, colors ->
                    val y = h * (if (i == 0) 0.33f else 0.67f)
                    drawLine(Brush.horizontalGradient(colors), Offset(w * 0.08f, y), Offset(w * 0.92f, y), h * 0.12f, StrokeCap.Round)
                    drawCircle(Color.White, h * 0.105f, Offset(w * (if (i == 0) 0.38f else 0.62f), y))
                }
            }
            4 -> {
                landscape(0f, 0f, w, h, DarkroomPalette.curveBlue)
                drawCircle(mark, h * 0.22f, Offset(w * 0.34f, h * 0.31f), style = Stroke(line))
                drawLine(mark, Offset(w * 0.45f, h * 0.48f), Offset(w * 0.67f, h * 0.79f), line * 2, StrokeCap.Round)
            }
            5 -> {
                val levels = listOf(2, 3, 5, 9, 6, 4, 5, 7, 8, 6, 4, 2, 1)
                val step = w / levels.size
                levels.forEachIndexed { i, level ->
                    val color = if (i == 0 || i == levels.lastIndex) mark else DarkroomPalette.ink2
                    drawLine(color, Offset(i * step + step / 2, h), Offset(i * step + step / 2, h * (1 - level / 10f)), step * 0.7f)
                }
            }
            else -> {
                landscape(0f, 0f, w, h, DarkroomPalette.curveBlue)
                drawRect(Color.Black.copy(alpha = 0.36f), size = Size(w / 2, h))
                drawLine(Color.White, Offset(w / 2, 0f), Offset(w / 2, h), line)
                drawCircle(mark, h * 0.105f)
            }
        }
    }
}
