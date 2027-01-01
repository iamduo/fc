package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.Stock
import java.util.Locale
import kotlin.math.abs

/** Stages are navigation only. Keep the stored edit, control IDs and metering unchanged. */
internal enum class EditingStage(val title: String) {
    DEVELOP("Develop"), OUTPUT("Output"), FINISH("Finish")
}

internal val calibrationAxes = listOf(Control.WARMTH, Control.TINT)

internal fun Edit.adjustedCalibration(): Control? =
    calibrationAxes.firstOrNull { offset(it) != 0.0 || it in pins }

internal fun Stock.axesFor(stage: EditingStage, calibrating: Boolean = false): List<Control> = when (stage) {
    EditingStage.DEVELOP -> when {
        slide && calibrating -> calibrationAxes
        paper || slide || isBW -> listOf(Control.EXPOSURE)
        else -> controls
    }
    EditingStage.OUTPUT -> when {
        paper -> listOf(Control.PAPER, Control.WARMTH, Control.TINT)
        isBW -> listOf(Control.PAPER)
        else -> emptyList()
    }
    EditingStage.FINISH -> emptyList()
}

internal fun Stock.controlTitle(axis: Control, edit: Edit): String = when (axis) {
    Control.EXPOSURE -> if (isDigital) "Exposure" else "Film Exposure"
    Control.PAPER -> if (isBW) {
        "Enlarger Exposure"
    } else when (PrintPaper.fromCode(edit.scanOutputId(this))) {
        PrintPaper.KODAK_2383 -> "Printer Exposure"
        PrintPaper.LAB_SCAN_M -> "Scan Balance"
        PrintPaper.DRUM_SCAN -> "PMT Gain"
        else -> "Print Exposure"
    }
    else -> axis.displayName
}

internal fun Stock.controlHelp(axis: Control, edit: Edit): String? = when (axis) {
    Control.EXPOSURE -> if (isDigital) null else "Change how much light reaches the film before development."
    Control.PAPER -> if (isBW) {
        "Enlarger exposure onto Multigrade fiber paper. Higher values darken the print."
    } else when (PrintPaper.fromCode(edit.scanOutputId(this))) {
        PrintPaper.KODAK_2383 -> "More printer light makes the cinema print darker."
        PrintPaper.LAB_SCAN_M -> "Bias the signal before converting the negative. Higher values darken the scan."
        PrintPaper.DRUM_SCAN -> "PMT scanner density gain for fluid-mount drum scans."
        else -> "More light on the paper makes the print darker."
    }
    else -> if (paper) "Balance the selected output without changing film exposure."
    else if (slide) "Calibrate the slide before development. For digital color, use Finish." else null
}

internal fun Edit.selectOutput(stock: Stock, output: PrintPaper): Edit {
    if (!stock.paper || scanOutputId(stock) == output.code) return this
    // Reselecting the current output must never unlock a frozen recipe.
    return copy(paper = output.code.takeUnless { it == (stock.defaultPaper ?: "endura") }, frozen = null)
}

@Composable
private fun AdjustmentMark() {
    val palette = LocalOpticalPalette.current
    Box(Modifier.size(5.dp).background(palette.signal, CircleShape))
}

@Composable
internal fun EditorStages(
    stage: EditingStage, stock: Stock, edit: Edit, select: (EditingStage) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Box(Modifier.fillMaxWidth().background(palette.rail).padding(horizontal = 12.dp)) {
        HairlineDivider(Modifier.align(Alignment.BottomCenter))
        Row {
            EditingStage.entries.forEach { item ->
                val active = stage == item
                val enabled = item == EditingStage.DEVELOP || stock.paper || stock.slide || stock.isBW
                val finished = item == EditingStage.FINISH && !edit.activeScan(stock).isIdentity
                Box(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 48.dp)
                        .testTag("stage-" + item.name.lowercase())
                        .semantics {
                            selected = active
                            if (finished) stateDescription = "Finish applied"
                        }
                        .clickable(enabled = enabled, role = Role.Tab) { select(item) },
                    contentAlignment = Alignment.Center,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Text(
                            item.title,
                            fontSize = 12.5.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                            color = if (active) palette.ink else if (enabled) palette.ink2 else palette.ink3.copy(alpha = 0.5f),
                        )
                        if (finished) AdjustmentMark()
                    }
                    if (active) {
                        Box(
                            Modifier
                                .align(Alignment.BottomCenter)
                                .width(52.dp)
                                .height(2.dp)
                                .background(palette.ink),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun AxisStatus(control: Control, edit: Edit) {
    val palette = LocalOpticalPalette.current
    if (control == Control.EXPOSURE && edit.autoExposure) {
        Text("Auto", fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
    }
    if (control in edit.pins) {
        Icon(Icons.Default.Lock, "Locked", tint = palette.ink2, modifier = Modifier.size(12.dp))
    }
}

/** The number itself is the precise-entry button, also when there is no axis selector. */
@Composable
internal fun DevelopmentReadout(
    stock: Stock, edit: Edit, axis: Control, value: Double, wide: Boolean, precise: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val formatted = remember(value) {
        val v = if (abs(value) < 0.005) 0.0 else value
        String.format(Locale.US, "%+.2f", v).replace('-', '−')
    }
    val fontSize = if (wide) 44.sp else 38.sp
    Row(
        modifier = Modifier
            .heightIn(min = AxisHeaderHeight)
            .semantics {
                text = AnnotatedString(stock.controlTitle(axis, edit))
                selected = true
            }
            .clickable(role = Role.Button, onClickLabel = "Enter precise value", onClick = precise),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = formatted,
            fontSize = fontSize,
            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"),
            fontWeight = FontWeight.Normal,
            letterSpacing = (-1).sp,
            modifier = Modifier.alignByBaseline(),
            lineHeight = fontSize,
            color = palette.ink,
            maxLines = 1,
        )
        Text(
            text = if (axis.ev) "EV" else "CC",
            fontSize = 10.sp,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 1.0.sp,
            color = palette.ink2,
            modifier = Modifier.alignByBaseline(),
        )
        AxisStatus(axis, edit)
    }
}

@Composable
internal fun DevelopmentAxes(
    stock: Stock, edit: Edit, stage: EditingStage, axis: Control,
    displayValue: Double, choose: (Control) -> Unit, precise: () -> Unit, openOutput: () -> Unit,
    wide: Boolean = false,
) {
    val palette = LocalOpticalPalette.current
    val calibrating = stage == EditingStage.DEVELOP && stock.slide && axis in calibrationAxes
    val controls = stock.axesFor(stage, calibrating)
    if (controls.size == 1) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            DevelopmentReadout(stock, edit, axis, displayValue, wide, precise)
            if (stage == EditingStage.DEVELOP && (stock.slide || stock.paper || stock.isBW)) {
                val adjusted = if (stock.slide) edit.adjustedCalibration() else null
                val output = if (stock.isBW) (edit.bwTone?.shortTitle ?: "Neutral")
                    else PrintPaper.fromCode(edit.scanOutputId(stock))?.label ?: "Output"
                Row(
                    Modifier
                        .heightIn(min = AxisHeaderHeight)
                        .semantics {
                            if (stock.slide) contentDescription = "Advanced Film Calibration"
                            if (adjusted != null) stateDescription = "Calibration applied"
                        }
                        .clickable(role = Role.Button, onClickLabel = if (stock.slide) null else "Open Output") {
                            if (stock.slide) choose(adjusted ?: Control.WARMTH)
                            else openOutput()
                        },
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (adjusted != null) AdjustmentMark()
                    if (!stock.slide) {
                        Text("Output ·", color = palette.ink2, fontSize = 12.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.sp)
                    }
                    Text(
                        if (stock.slide) "Calibration" else output,
                        color = palette.ink,
                        fontSize = 12.sp,
                        letterSpacing = 0.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                        null,
                        tint = palette.ink2,
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
        }
        return
    }
    Row(
        Modifier.fillMaxWidth().heightIn(min = AxisHeaderHeight),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (calibrating) {
            Row(
                Modifier
                    .weight(1.35f)
                    .heightIn(min = AxisHeaderHeight)
                    .clickable(role = Role.Button) { choose(Control.EXPOSURE) },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
            ) {
                Icon(
                    Icons.AutoMirrored.Filled.KeyboardArrowLeft,
                    null,
                    tint = palette.ink2,
                    modifier = Modifier.size(16.dp),
                )
                Text("Film Exposure", color = palette.ink2, fontSize = 11.5.sp, lineHeight = 14.sp)
            }
        }
        controls.forEach { control ->
            val active = axis == control
            val value = if (active) displayValue else edit.offset(control)
            val pillShape = RoundedCornerShape(6.dp)
            Column(
                Modifier
                    .weight(if (control.ev) 1.45f else 1f)
                    .heightIn(min = AxisHeaderHeight)
                    .clip(pillShape)
                    .background(if (active) palette.elev else Color.Transparent)
                    .semantics { selected = active }
                    .clickable(role = Role.Button, onClickLabel = if (active) "Enter precise value" else null) {
                        if (active) precise() else choose(control)
                    }
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    stock.controlTitle(control, edit),
                    fontSize = 12.sp,
                    letterSpacing = 0.sp,
                    lineHeight = 16.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (active) palette.ink else palette.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    AxisStatus(control, edit)
                    Text(
                        control.label(value, unit = active && control.ev),
                        fontSize = 10.sp,
                        lineHeight = 13.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) palette.ink else palette.ink2,
                    )
                }
            }
        }
    }
}

/** Stock and negative output occupy the same slot in the deck. */
@Composable
internal fun DeckSelector(
    title: String, subtitle: String, diverged: Boolean, modifier: Modifier, open: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Row(
        modifier
            .fillMaxHeight()
            .clickable(role = Role.Button, onClick = open)
            .padding(end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            Modifier
                .width(2.5.dp)
                .height(34.dp)
                .background(if (diverged) palette.signal else palette.ink.copy(alpha = 0.55f), CircleShape),
        )
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    title,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = (-0.3).sp,
                    color = palette.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                Icon(Icons.Default.KeyboardArrowDown, null, tint = palette.ink2, modifier = Modifier.size(14.dp))
            }
            Text(
                subtitle,
                fontSize = 12.sp,
                lineHeight = 16.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = 0.sp,
                color = if (diverged) palette.signal else palette.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
internal fun OutputPicker(
    stock: Stock, edit: Edit, stockName: String, modifier: Modifier, update: (Edit) -> Unit, compare: () -> Unit,
) {
    val active = PrintPaper.fromCode(edit.scanOutputId(stock)) ?: return
    var showSheet by remember { mutableStateOf(false) }
    Box(modifier) {
        DeckSelector(active.label, stockName, false, Modifier.fillMaxWidth().testTag("output-picker")) {
            showSheet = true
        }
    }
    if (showSheet) {
        OutputPickerSheet(
            stock = stock,
            edit = edit,
            stockName = stockName,
            onSelectPaper = { output -> update(edit.selectOutput(stock, output)) },
            onCompare = compare,
            onDismiss = { showSheet = false },
        )
    }
}

@Composable
internal fun SlideProofs(
    edit: Edit, decision: Decision, point: Offset, modifier: Modifier,
    render: suspend (Edit) -> Bitmap?, update: (Edit) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (mode in listOf("lightbox", "lab_scan")) {
            val active = edit.slideView == mode
            val proof = edit.copy(slideView = mode)
            val image by produceState<Bitmap?>(null, proof, decision) { value = render(proof) }
            Column(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .semantics { selected = active }
                    .clickable(role = Role.RadioButton) { if (!active) update(proof) },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.height(34.dp), contentAlignment = Alignment.Center) {
                    Text(
                        if (mode == "lightbox") "Lightbox" else "Lab Scan",
                        fontSize = 11.5.sp,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 0.6.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                        color = if (active) palette.ink else palette.ink2,
                    )
                }
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(4.dp))
                        .background(palette.well)
                        .proofBorder(active),
                ) {
                    image?.let { DetailCrop(it, point, Modifier.fillMaxSize(), fraction = .42f) }
                }
            }
        }
    }
}
