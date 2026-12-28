package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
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
        paper || slide -> listOf(Control.EXPOSURE)
        else -> controls
    }
    EditingStage.OUTPUT -> if (paper) listOf(Control.PAPER, Control.WARMTH, Control.TINT) else emptyList()
    EditingStage.FINISH -> emptyList()
}

internal fun Stock.controlTitle(axis: Control, edit: Edit): String = when (axis) {
    Control.EXPOSURE -> if (id == "neutral") "Exposure" else "Film Exposure"
    Control.PAPER -> when (PrintPaper.fromCode(edit.scanOutputId(this))) {
        PrintPaper.KODAK_2383 -> "Printer Exposure"
        PrintPaper.LAB_SCAN_M -> "Scan Balance"
        else -> "Print Exposure"
    }
    else -> axis.displayName
}

internal fun Stock.controlHelp(axis: Control, edit: Edit): String? = when (axis) {
    Control.EXPOSURE -> if (id == "neutral") null else "Change how much light reaches the film before development."
    Control.PAPER -> when (PrintPaper.fromCode(edit.scanOutputId(this))) {
        PrintPaper.KODAK_2383 -> "More printer light makes the cinema print darker."
        PrintPaper.LAB_SCAN_M -> "Bias the signal before converting the negative. Higher values darken the scan."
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
    Box(Modifier.size(5.dp).background(FcColors.Marker, CircleShape))
}

@Composable
internal fun EditorStages(
    stage: EditingStage, stock: Stock, edit: Edit, select: (EditingStage) -> Unit,
) {
    Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp)) {
        HairlineDivider(Modifier.align(Alignment.BottomCenter))
        Row {
            EditingStage.entries.forEach { item ->
                val active = stage == item
                val enabled = item == EditingStage.DEVELOP || stock.paper || stock.slide
                val finished = item == EditingStage.FINISH && !edit.activeScan(stock).isIdentity
                Box(Modifier.weight(1f).heightIn(min = 44.dp).testTag("stage-" + item.name.lowercase())
                    .semantics {
                        selected = active
                        if (finished) stateDescription = "Finish applied"
                    }
                    .clickable(enabled = enabled, role = Role.Tab) { select(item) },
                    contentAlignment = Alignment.Center) {
                    Row(verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text(item.title, fontSize = 13.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (active) FcColors.Ink else if (enabled) FcColors.Silver else FcColors.SilverDim)
                        if (finished) AdjustmentMark()
                    }
                    if (active) Box(Modifier.align(Alignment.BottomCenter).width(54.dp)
                        .height(1.5.dp).background(FcColors.Marker))
                }
            }
        }
    }
}

@Composable
internal fun DevelopmentAxes(
    stock: Stock, edit: Edit, stage: EditingStage, axis: Control,
    displayValue: Double, choose: (Control) -> Unit, precise: () -> Unit, openOutput: () -> Unit,
) {
    val calibrating = stage == EditingStage.DEVELOP && stock.slide && axis in calibrationAxes
    Row(Modifier.fillMaxWidth().heightIn(min = AxisHeaderHeight), verticalAlignment = Alignment.CenterVertically) {
        if (calibrating) {
            Row(Modifier.weight(1.48f).heightIn(min = AxisHeaderHeight)
                .clickable(role = Role.Button) { choose(Control.EXPOSURE) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, null,
                    tint = FcColors.Silver, modifier = Modifier.size(16.dp))
                Text("Film Exposure", color = FcColors.Silver, fontSize = 12.sp, lineHeight = 14.sp)
            }
        }
        stock.axesFor(stage, calibrating).forEach { control ->
            val active = axis == control
            val value = if (active) displayValue else edit.offset(control)
            Column(Modifier.weight(if (control.ev) 1.48f else 1f).heightIn(min = AxisHeaderHeight)
                .semantics { selected = active }
                .clickable(role = Role.Button, onClickLabel = if (active) "Enter precise value" else null) {
                    if (active) precise() else choose(control)
                },
                verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(stock.controlTitle(control, edit), fontSize = 12.sp, lineHeight = 14.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (active) FcColors.Ink else FcColors.Silver)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    if (control == Control.EXPOSURE && edit.autoExposure) {
                        Text("Auto", fontSize = 9.sp, color = FcColors.Marker)
                    }
                    if (control in edit.pins) {
                        Icon(Icons.Default.Lock, null, tint = if (active) FcColors.Marker else FcColors.SilverDim,
                            modifier = Modifier.size(9.dp))
                    }
                    Text(control.label(value, unit = active && control.ev),
                        fontSize = 11.sp, lineHeight = 15.sp, fontFamily = FontFamily.Monospace,
                        color = if (active) FcColors.Marker else FcColors.SilverDim)
                }
            }
        }
        if (stage == EditingStage.DEVELOP && !calibrating && (stock.slide || stock.paper)) {
            val adjusted = if (stock.slide) edit.adjustedCalibration() else null
            val output = PrintPaper.fromCode(edit.scanOutputId(stock))?.label ?: "Output"
            Row(Modifier.weight(1.48f).heightIn(min = AxisHeaderHeight)
                .semantics {
                    if (stock.slide) contentDescription = "Advanced Film Calibration"
                    if (adjusted != null) stateDescription = "Calibration applied"
                }
                .clickable(role = Role.Button, onClickLabel = if (stock.slide) null else "Open Output") {
                    if (stock.slide) choose(adjusted ?: Control.WARMTH)
                    else openOutput()
                },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp, Alignment.End)) {
                if (adjusted != null) AdjustmentMark()
                Column(horizontalAlignment = Alignment.End) {
                    if (stock.slide) Text("ADVANCED", color = FcColors.SilverDim, fontFamily = FontFamily.Monospace,
                        fontSize = 9.sp, lineHeight = 12.sp, letterSpacing = 0.6.sp)
                    Text(if (stock.slide) "Film Calibration" else output,
                        color = FcColors.Silver, fontSize = 12.sp, lineHeight = 15.sp)
                }
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null,
                    tint = FcColors.Silver, modifier = Modifier.size(16.dp))
            }
        }
    }
}

/** Stock and negative output occupy the same slot in the deck. */
@Composable
internal fun DeckSelector(
    title: String, subtitle: String, diverged: Boolean, modifier: Modifier, open: () -> Unit,
) {
    Row(modifier.fillMaxHeight().clickable(role = Role.Button, onClick = open).padding(end = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.width(3.dp).height(40.dp)
            .background(if (diverged) FcColors.Marker else Color.White.copy(alpha = 0.55f), CircleShape))
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.4).sp,
                    color = FcColors.Ink, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false))
                Icon(Icons.Default.KeyboardArrowDown, null, tint = FcColors.Silver, modifier = Modifier.size(14.dp))
            }
            Text(subtitle, fontSize = 10.sp, fontFamily = FontFamily.Monospace,
                color = if (diverged) FcColors.Marker else FcColors.SilverDim,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun OutputPicker(
    stock: Stock, edit: Edit, stockName: String, modifier: Modifier, update: (Edit) -> Unit, compare: () -> Unit,
) {
    val active = PrintPaper.fromCode(edit.scanOutputId(stock)) ?: return
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        DeckSelector(active.label, stockName, false, Modifier.fillMaxWidth().testTag("output-picker")) {
            expanded = true
        }
        DropdownMenu(expanded, onDismissRequest = { expanded = false }, containerColor = FcColors.Panel) {
            PrintPaper.entries.forEach { output ->
                DropdownMenuItem(text = {
                    Text(output.label, color = if (active == output) FcColors.Marker else FcColors.Ink)
                }, modifier = Modifier.semantics { selected = active == output }, onClick = {
                    expanded = false
                    update(edit.selectOutput(stock, output))
                })
            }
            HairlineDivider()
            DropdownMenuItem(text = { Text("Compare 4", color = FcColors.Silver) },
                modifier = Modifier.testTag("compare-outputs"), onClick = {
                    expanded = false
                    compare()
                })
        }
    }
}

@Composable
internal fun SlideProofs(
    edit: Edit, decision: Decision, point: Offset, modifier: Modifier,
    render: suspend (Edit) -> Bitmap?, update: (Edit) -> Unit,
) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (mode in listOf("lightbox", "lab_scan")) {
            val active = edit.slideView == mode
            val proof = edit.copy(slideView = mode)
            // A change of view alone reuses both proofs. A changed edit or lab decision refreshes both.
            val image by produceState<Bitmap?>(null, proof, decision) { value = render(proof) }
            Column(Modifier.weight(1f).fillMaxHeight().semantics { selected = active }
                .clickable(role = Role.RadioButton) { if (!active) update(proof) },
                horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.height(AxisHeaderHeight), contentAlignment = Alignment.Center) {
                    Text(if (mode == "lightbox") "Lightbox" else "Lab Scan", fontSize = 12.sp, lineHeight = 14.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) FcColors.Ink else FcColors.Silver)
                }
                Box(Modifier.weight(1f).fillMaxWidth().background(FcColors.Panel)
                    .border(1.dp, if (active) FcColors.Ink else FcColors.Rule)) {
                    image?.let { DetailCrop(it, point, Modifier.fillMaxSize(), fraction = .42f) }
                }
            }
        }
    }
}
