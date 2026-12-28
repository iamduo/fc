package studio.filmcomputer.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.Stock

/** Stages are navigation only. Keep the stored edit, control IDs and metering unchanged. */
internal enum class EditingStage(val title: String) {
    DEVELOP("Develop"), OUTPUT("Output"), FINISH("Finish")
}

internal fun Stock.axesFor(stage: EditingStage): List<Control> = when (stage) {
    EditingStage.DEVELOP -> if (paper) listOf(Control.EXPOSURE) else controls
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
        else if (slide) "Adjust the film balance before development." else null
}

internal fun Edit.selectOutput(stock: Stock, output: PrintPaper): Edit {
    if (!stock.paper || scanOutputId(stock) == output.code) return this
    // Reselecting the current output must never unlock a frozen recipe.
    return copy(paper = output.code.takeUnless { it == (stock.defaultPaper ?: "endura") }, frozen = null)
}

@Composable
internal fun EditorStages(
    stage: EditingStage, stock: Stock, edit: Edit, select: (EditingStage) -> Unit,
) {
    val hasOutput = stock.paper || stock.slide
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
        EditingStage.entries.forEach { item ->
            val active = stage == item
            val finished = item == EditingStage.FINISH && !edit.activeScan(stock).isIdentity
            Box(Modifier.weight(1f)) {
                PanelOption(item.title, active, Modifier.fillMaxWidth().testTag("stage-" + item.name.lowercase())
                    .semantics {
                        role = Role.Tab
                        selected = active
                        if (finished) stateDescription = "Finish applied"
                    }, enabled = item == EditingStage.DEVELOP || hasOutput) { select(item) }
                if (finished) Box(Modifier.align(Alignment.CenterEnd).padding(end = 9.dp)
                    .size(6.dp).background(FcColors.Marker, CircleShape))
            }
        }
    }
}

@Composable
internal fun OutputPicker(stock: Stock, edit: Edit, update: (Edit) -> Unit, compare: () -> Unit) {
    if (stock.slide) {
        val lightbox = edit.slideView == "lightbox"
        Row(Modifier.fillMaxWidth()) {
            PanelOption("Lightbox", lightbox, Modifier.weight(1f).semantics { selected = lightbox }) {
                update(edit.copy(slideView = "lightbox"))
            }
            PanelOption("Lab Scan", !lightbox, Modifier.weight(1f).semantics { selected = !lightbox }) {
                update(edit.copy(slideView = "lab_scan"))
            }
        }
        Text(if (lightbox) "View the transparency against the bare lamp. Finish edits are kept for Lab Scan."
            else "Use the clear film base as white. Finish edits apply to this view.",
            fontSize = 13.sp, lineHeight = 18.sp, color = FcColors.Silver,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 14.dp))
        return
    }
    val active = PrintPaper.fromCode(edit.scanOutputId(stock)) ?: return
    var expanded by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).testTag("output-picker")
                .clickable(role = Role.Button, onClickLabel = "Choose output") { expanded = true }
                .padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Column {
                    Text(active.label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                    Text(when (active) {
                        PrintPaper.KODAK_2383 -> "Cinema print"
                        PrintPaper.LAB_SCAN_M -> "Direct negative scan"
                        else -> "Optical print"
                    }, fontSize = 11.sp, color = FcColors.Silver)
                }
                Icon(Icons.Default.KeyboardArrowDown, null, tint = FcColors.Marker, modifier = Modifier.size(18.dp))
            }
            DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                PrintPaper.entries.forEach { output ->
                    DropdownMenuItem(text = {
                        Text(output.label, color = if (active == output) FcColors.Marker else FcColors.Ink)
                    }, modifier = Modifier.semantics { selected = active == output }, onClick = {
                        expanded = false
                        update(edit.selectOutput(stock, output))
                    })
                }
            }
        }
        ScanTextButton("4 Outputs", modifier = Modifier.testTag("compare-outputs"), action = compare)
    }
    HairlineDivider()
}
