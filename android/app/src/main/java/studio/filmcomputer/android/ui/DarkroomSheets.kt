package studio.filmcomputer.android.ui

import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Science
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.ExportFormat
import studio.filmcomputer.android.core.ExportSaveDestination
import studio.filmcomputer.android.core.FilmOptions
import studio.filmcomputer.android.core.FilmStoragePaths
import studio.filmcomputer.android.core.Finish
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.IntentMode
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.NormRect
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.StockLabVariation
import studio.filmcomputer.android.core.VirtualStock
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StockAndFinishSheet(
    vm: AppViewModel,
    edit: Edit,
    frame: Frame?,
    isRaw: Boolean,
    onUpdateEdit: ((Edit) -> Edit) -> Unit,
    onOpenStockLab: (() -> Unit)?,
    onOpenFilterData: (LensFilter) -> Unit,
    onDismiss: () -> Unit,
) {
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var tab by remember { mutableIntStateOf(0) } // 0 = Stock, 1 = Finish
    val roll = frame?.let { vm.index.rollFor(it.id) }
    var applyScopeRoll by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = FcColors.Panel,
        contentColor = FcColors.Ink,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(modifier = Modifier.fillMaxWidth()) {
                PanelOption("Film stock", tab == 0, Modifier.weight(1f)) { tab = 0 }
                PanelOption("Film finish", tab == 1, Modifier.weight(1f)) { tab = 1 }
            }

            if (tab == 0) {
                if (roll != null && frame != null) {
                    val rollStockIdx = catalog.indexOfStock(roll.stockId)
                    Row(modifier = Modifier.fillMaxWidth()) {
                        PanelOption("This frame", !applyScopeRoll, Modifier.weight(1f)) { applyScopeRoll = false }
                        PanelOption("Roll default", applyScopeRoll, Modifier.weight(1f)) { applyScopeRoll = true }
                    }
                    if (edit.individualStock && edit.index != rollStockIdx) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(
                                onClick = {
                                    onUpdateEdit { it.copy(index = rollStockIdx, individualStock = false, virtual = null, paper = null, frozen = null) }
                                },
                                modifier = Modifier.weight(1f),
                            ) { Text("Use roll stock", fontSize = 11.sp) }
                            OutlinedButton(
                                onClick = { vm.setRollStock(roll.id, stock.id, applyToAll = false) },
                                modifier = Modifier.weight(1f),
                            ) { Text("Make roll default", fontSize = 11.sp) }
                        }
                    }
                }

                // Stock contact sheet grouped by family
                catalog.groupedStocks().forEach { (groupTitle, entries) ->
                    SectionCaption(groupTitle, Modifier.padding(top = 4.dp))
                    entries.chunked(2).forEach { row ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            row.forEach { (idx, s) ->
                                val selected = edit.index == idx && edit.virtual == null
                                Row(
                                    modifier = Modifier
                                        .weight(1f)
                                        .background(if (selected) FcColors.PanelElevated else FcColors.Surround)
                                        .border(0.5.dp, if (selected) FcColors.Marker else FcColors.Rule)
                                        .clickable {
                                            if (applyScopeRoll && roll != null) {
                                                vm.setRollStock(roll.id, s.id, applyToAll = false)
                                            } else {
                                                onUpdateEdit {
                                                    it.copy(
                                                        index = idx,
                                                        individualStock = roll != null && s.id != roll.stockId,
                                                        virtual = null,
                                                        paper = if (it.index == idx && s.paper) it.paper else null,
                                                        oneLight = if (s.hasOneLightEnlarger) it.oneLight else false,
                                                        frozen = null,
                                                    )
                                                }
                                            }
                                        }
                                        .padding(horizontal = 10.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .width(3.dp)
                                            .height(28.dp)
                                            .background(if (selected) FcColors.Marker else Color.Transparent),
                                    )
                                    Column {
                                        Text(s.name, fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium, letterSpacing = (-0.3).sp, color = FcColors.Ink)
                                        Text(s.family.uppercase(), fontSize = 9.sp, fontFamily = FontFamily.Monospace, letterSpacing = 0.8.sp, color = if (selected) FcColors.Marker else FcColors.SilverDim)
                                    }
                                }
                            }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }

                if (vm.virtualStocks.isNotEmpty()) {
                    SectionCaption("Saved virtual stocks", Modifier.padding(top = 4.dp))
                    vm.virtualStocks.forEach { vs ->
                        val parentIdx = catalog.stocks.indexOfFirst { it.parent == vs.parent }.coerceAtLeast(0)
                        val selected = edit.virtual?.fingerprint == vs.fingerprint
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(if (selected) FcColors.PanelElevated else FcColors.Surround, RoundedCornerShape(4.dp))
                                .border(if (selected) 1.dp else 0.5.dp, if (selected) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
                                .clickable {
                                    onUpdateEdit {
                                        it.copy(
                                            index = parentIdx,
                                            virtual = vs,
                                            paper = if (it.index == parentIdx) it.paper else null,
                                            frozen = null,
                                        )
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(vs.name, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                                Text("${vs.parent} · ${vs.changes.size} changes", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                            }
                            IconButton(onClick = { vm.deleteVirtualStock(vs) }, modifier = Modifier.size(28.dp)) {
                                Icon(Icons.Default.Close, "Delete", tint = FcColors.SilverDim, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }

                if (onOpenStockLab != null && stock.axes != null) {
                    OutlinedButton(onClick = onOpenStockLab, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.Default.Science, null, modifier = Modifier.size(16.dp), tint = FcColors.Marker)
                        Spacer(Modifier.width(8.dp))
                        Text("Open Stock Lab", color = FcColors.Ink)
                    }
                }
            } else {
                // Film finish tab
                if (frame == null && isRaw) {
                    AutoExposureControl(edit.autoExposure) { on -> onUpdateEdit { it.withAutoExposure(on) } }
                    HairlineDivider()
                }
                if (stock.id == "neutral") {
                    Text("Select a film stock to adjust grain, halation, diffusion, and filters.", color = FcColors.Silver)
                } else {
                    val isDefault = edit.finish == Finish() && edit.lens == null && !edit.oneLight &&
                        stock.overridePaper(edit.paper, catalog) == null && !edit.stockGrain
                    PanelHeading(
                        title = "Film finish",
                        caption = edit.stockName(catalog),
                        trailing = {
                            if (!isDefault) {
                                TextButton(onClick = {
                                    onUpdateEdit { it.copy(finish = Finish(), oneLight = false, paper = null, stockGrain = false).withLens(null) }
                                }) { Text("Reset", color = FcColors.Marker) }
                            }
                        },
                    )

                    // Animated spectral filter mount (lens barrel + live proof + spring bayonet rings)
                    SpectralFiltersMount(
                        mounted = edit.lens,
                        proofBitmap = if (frame != null) vm.activePreview else null,
                        onSelect = { lf -> onUpdateEdit { it.withLens(lf) } },
                        onOpenDataSheet = { lf -> onOpenFilterData(lf) },
                    )

                    HairlineDivider()

                    // Lab balance
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        SectionCaption("Lab balance")
                        if (!isRaw) Text("Requires RAW", fontSize = 11.sp, color = FcColors.SilverDim)
                    }
                    Row(modifier = Modifier.fillMaxWidth()) {
                        PanelOption("Balanced", !edit.oneLight, Modifier.weight(1f)) {
                            onUpdateEdit { it.copy(oneLight = false, frozen = null) }
                        }
                        PanelOption("One-light", edit.oneLight, Modifier.weight(1f), enabled = isRaw) {
                            onUpdateEdit { it.copy(oneLight = true, frozen = null) }
                        }
                    }

                    // Output paper (color negatives only)
                    if (stock.paper) {
                        val activePaper = stock.effectivePaper(edit.paper, catalog)
                        val defaultPaper = stock.defaultPaper ?: "endura"
                        SectionCaption("Output")
                        Column(modifier = Modifier.fillMaxWidth()) {
                            PrintPaper.entries.chunked(2).forEach { row ->
                                Row(modifier = Modifier.fillMaxWidth()) {
                                    row.forEach { p ->
                                        PanelOption(p.label, activePaper == p.code, Modifier.weight(1f)) {
                                            val stored = if (p.code == defaultPaper) null else p.code
                                            onUpdateEdit { it.copy(paper = stored, frozen = null) }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Film long edge (gate mm)
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        SectionCaption("Film long edge")
                        Text("${edit.finish.gateMm.toInt()} mm", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Marker)
                    }
                    Row(modifier = Modifier.fillMaxWidth()) {
                        FilmOptions.gates.forEach { mm ->
                            PanelOption(mm.toString(), abs(edit.finish.gateMm - mm) < 0.1, Modifier.weight(1f)) {
                                onUpdateEdit { it.copy(finish = it.finish.copy(gateMm = mm.toDouble())) }
                            }
                        }
                    }

                    FinishSlider("Grain", edit.finish.grain) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(grain = v)) }
                    }
                    FinishSlider("Halation", edit.finish.halation) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(halation = v)) }
                    }
                    FinishSlider("Diffusion", edit.finish.diffusion) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(diffusion = v)) }
                    }

                    if (stock.slide && edit.virtual == null) {
                        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("Stock grain · Experimental", fontSize = 13.sp, color = FcColors.Silver)
                            PanelSwitch(
                                checked = edit.stockGrain,
                                onCheckedChange = { on -> onUpdateEdit { it.copy(stockGrain = on) } },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun AutoExposureControl(enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(modifier = Modifier.weight(1f)) {
            Text("Auto exposure", fontSize = 14.sp, color = FcColors.Ink)
            Text(if (enabled) "Meter the RAW before film" else "Keep camera exposure", fontSize = 12.sp, color = FcColors.Silver)
        }
        PanelSwitch(checked = enabled, onCheckedChange = onChange)
    }
}

@Composable
private fun FinishSlider(label: String, value: Double, onChange: (Double) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(label, fontSize = 13.sp, color = FcColors.Ink)
            Text(
                String.format(Locale.US, "%.2f", value),
                fontSize = 12.sp,
                fontFamily = FontFamily.Monospace,
                color = if (abs(value - 1.0) > 0.01) FcColors.Marker else FcColors.Silver,
                modifier = Modifier.clickable { onChange(1.0) },
            )
        }
        PrecisionScaleTrack(
            value = value.toFloat(),
            minVal = 0f,
            maxVal = 2f,
            defaultVal = 1f,
            majorCount = 4,
            minorPerMajor = 5,
            step = 0.05f,
            onChange = { onChange((it * 20).roundToInt() / 20.0) },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FilterDataSheetModal(
    initialFilter: LensFilter,
    mounted: LensFilter?,
    onMount: (LensFilter?) -> Unit,
    onDismiss: () -> Unit,
) {
    var selected by remember { mutableStateOf(initialFilter) }
    var compensated by remember { mutableStateOf(false) }
    var showDensity by remember { mutableStateOf(false) }
    var probeIdx by remember { mutableIntStateOf(5) } // 450 nm

    val values = List(31) { i ->
        when {
            showDensity && compensated -> selected.compDensity(i)
            showDensity -> selected.density10nm[i]
            compensated -> selected.compTransmittance(i)
            else -> selected.rawTransmittance(i)
        }
    }
    val nm = 400 + probeIdx * 10
    val probeVal = values[probeIdx]

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel, sheetState = rememberModalBottomSheetState(true)) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 28.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PanelHeading("${selected.code} · ${selected.label}", "${selected.family} · ${selected.mired} · ${selected.compensation}")

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                LensFilter.entries.forEach { lf ->
                    PanelOption(lf.code, lf == selected, Modifier.weight(1f)) { selected = lf }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                PanelOption("Raw", !compensated, Modifier.weight(1f)) { compensated = false }
                PanelOption("Compensated", compensated, Modifier.weight(1f)) { compensated = true }
                PanelOption("%T", !showDensity, Modifier.weight(1f)) { showDensity = false }
                PanelOption("Density", showDensity, Modifier.weight(1f)) { showDensity = true }
            }

            SpectralCurveCanvas(
                curves = listOf(values),
                colors = listOf(FcColors.CurveAmber),
                minY = if (showDensity) -0.5 else 0.0,
                maxY = if (showDensity) 2.0 else 160.0,
                highlightIndex = probeIdx,
                modifier = Modifier.fillMaxWidth().height(170.dp).border(0.5.dp, FcColors.Rule),
            )

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text("$nm nm", fontFamily = FontFamily.Monospace, color = FcColors.Marker, fontSize = 13.sp)
                Text(
                    if (showDensity) String.format(Locale.US, "D = %.3f", probeVal)
                    else String.format(Locale.US, "%.1f%% T", probeVal),
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Ink,
                    fontSize = 13.sp,
                )
            }
            Slider(
                value = probeIdx.toFloat(),
                onValueChange = { probeIdx = it.roundToInt().coerceIn(0, 30) },
                valueRange = 0f..30f,
                colors = SliderDefaults.colors(thumbColor = FcColors.Marker, activeTrackColor = FcColors.Marker),
            )

            Text(selected.summary, fontSize = 13.sp, color = FcColors.Ink)
            Text(selected.curveNote, fontSize = 12.sp, color = FcColors.Silver)

            Button(
                onClick = { onMount(if (mounted == selected) null else selected); onDismiss() },
                colors = ButtonDefaults.buttonColors(containerColor = FcColors.Marker, contentColor = Color.Black),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(if (mounted == selected) "Remove ${selected.code}" else "Mount ${selected.code} on lens", fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StockLabSheet(
    vm: AppViewModel,
    frame: Frame,
    edit: Edit,
    onApply: (VirtualStock?) -> Unit,
    onDismiss: () -> Unit,
) {
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { return }
    val axes = stock.axes ?: return
    val changes = remember(stock.id) {
        mutableStateMapOf<String, Double>().apply {
            edit.virtual?.changes?.forEach { (k, v) -> put(k, v) }
        }
    }
    var record by remember { mutableStateOf("r") } // r, g, b, interaction
    var field by remember { mutableStateOf("contrast") }
    val axisKey = if (record == "interaction") "interaction" else "$record.$field"
    val axis = axes[axisKey]
    var variations by remember { mutableStateOf<List<StockLabVariation>>(emptyList()) }
    var curveMode by remember { mutableIntStateOf(0) } // 0=Sens, 1=Dye, 2=H&D
    var showSaveDialog by remember { mutableStateOf(false) }

    LaunchedEffect(axisKey, changes.toMap()) {
        variations = vm.engine.renderStockLabVariations(frame, edit, changes.toMap(), axisKey)
    }

    val activeProfile = variations.firstOrNull { abs(it.value - (changes[axisKey] ?: 0.0)) < 1e-4 }?.profile ?: stock.baseline

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel, sheetState = rememberModalBottomSheetState(true)) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 24.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            PanelHeading(
                "Stock Lab",
                stock.name,
                trailing = {
                    TextButton(onClick = { changes.clear() }) { Text("Reset", color = FcColors.Marker) }
                },
            )

            // Spectral / H&D plot
            Row(modifier = Modifier.fillMaxWidth()) {
                PanelOption("Sensitivity", curveMode == 0, Modifier.weight(1f)) { curveMode = 0 }
                PanelOption("Dyes", curveMode == 1, Modifier.weight(1f)) { curveMode = 1 }
                PanelOption("H&D Curve", curveMode == 2, Modifier.weight(1f)) { curveMode = 2 }
            }
            if (activeProfile != null) {
                val curves = when (curveMode) {
                    0 -> activeProfile.sensitivity
                    1 -> activeProfile.dyes
                    else -> activeProfile.curves
                }
                val base = stock.baseline?.let {
                    when (curveMode) {
                        0 -> it.sensitivity
                        1 -> it.dyes
                        else -> it.curves
                    }
                }
                val allVals = (curves + (base ?: emptyList())).flatten()
                SpectralCurveCanvas(
                    curves = curves,
                    baselineCurves = base,
                    colors = listOf(FcColors.CurveRed, FcColors.CurveGreen, FcColors.CurveBlue),
                    minY = allVals.minOrNull() ?: 0.0,
                    maxY = (allVals.maxOrNull() ?: 1.0).coerceAtLeast((allVals.minOrNull() ?: 0.0) + 0.1),
                    modifier = Modifier.fillMaxWidth().height(130.dp).border(0.5.dp, FcColors.Rule),
                )
            }

            // Record picker
            Row(modifier = Modifier.fillMaxWidth()) {
                listOf("r" to "Red", "g" to "Green", "b" to "Blue", "interaction" to "Interlayer").forEach { (k, lbl) ->
                    PanelOption(lbl, record == k, Modifier.weight(1f)) { record = k }
                }
            }

            if (record != "interaction") {
                val fields = listOf("peak" to "Peak", "width" to "Width", "shift" to "Shift", "contrast" to "Contrast", "maximum" to "D-max", "dye" to "Dye λ", "spread" to "Spread", "strength" to "Strength")
                LazyRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    items(fields) { (k, lbl) ->
                        PanelOption(lbl, field == k, Modifier.width(74.dp)) { field = k }
                    }
                }
            }

            // 5 variations
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                variations.forEach { v ->
                    val isSel = abs(v.value - (changes[axisKey] ?: 0.0)) < 1e-4
                    Column(
                        modifier = Modifier.weight(1f).clickable {
                            if (abs(v.value) < 1e-6) changes.remove(axisKey) else changes[axisKey] = v.value
                        },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            modifier = Modifier.fillMaxWidth().aspectRatio(1f).background(FcColors.Surround)
                                .border(if (isSel) 2.dp else 0.5.dp, if (isSel) FcColors.Marker else FcColors.Rule),
                        ) {
                            v.bitmap?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                        }
                        Text(String.format(Locale.US, "%+.1f", v.value), fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = if (isSel) FcColors.Marker else FcColors.SilverDim)
                    }
                }
            }

            if (axis != null) {
                val cur = changes[axisKey] ?: 0.0
                Slider(
                    value = cur.toFloat(),
                    onValueChange = {
                        val snapped = ((it / axis.step).roundToInt() * axis.step).coerceIn(axis.lo, axis.hi)
                        if (abs(snapped) < 1e-6) changes.remove(axisKey) else changes[axisKey] = snapped
                    },
                    valueRange = axis.lo.toFloat()..axis.hi.toFloat(),
                    colors = SliderDefaults.colors(thumbColor = FcColors.Marker, activeTrackColor = FcColors.Marker),
                )
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    onClick = { showSaveDialog = true },
                    enabled = changes.isNotEmpty(),
                    modifier = Modifier.weight(1f),
                ) { Text("Save as stock") }
                Button(
                    onClick = {
                        if (changes.isEmpty()) onApply(null)
                        else onApply(VirtualStock("${stock.name} Draft", stock.parent, stock.revision, stock.model, catalog.transform, changes.toMap()))
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = FcColors.Marker, contentColor = Color.Black),
                    modifier = Modifier.weight(1f),
                ) { Text("Apply once", fontWeight = FontWeight.SemiBold) }
            }
        }
    }

    if (showSaveDialog) {
        var name by remember { mutableStateOf("${stock.name} Custom") }
        AlertDialog(
            onDismissRequest = { showSaveDialog = false },
            containerColor = FcColors.Panel,
            title = { Text("Save virtual stock") },
            text = { OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("Name") }, singleLine = true) },
            confirmButton = {
                TextButton(onClick = {
                    val vs = VirtualStock(name.trim().ifBlank { "${stock.name} Custom" }, stock.parent, stock.revision, stock.model, catalog.transform, changes.toMap())
                    vm.saveVirtualStock(vs)
                    showSaveDialog = false
                    onApply(vs)
                }) { Text("Save", color = FcColors.Marker) }
            },
            dismissButton = { TextButton(onClick = { showSaveDialog = false }) { Text("Cancel") } },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LabTechSheet(
    vm: AppViewModel,
    frame: Frame,
    edit: Edit,
    inspectPoint: Offset,
    onDismiss: () -> Unit,
) {
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { return }
    val decision = vm.activeDecision

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel, sheetState = rememberModalBottomSheetState(true)) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PanelHeading(
                "Lab Tech",
                "${decision.source.replaceFirstChar { it.uppercase() }} · ${decision.status}",
                trailing = {
                    PanelSwitch(
                        checked = edit.assisted,
                        onCheckedChange = { on -> vm.updateEdit(frame) { it.copy(assisted = on, frozen = null) } },
                    )
                },
            )

            Text(decision.reason, fontSize = 13.sp, color = FcColors.Silver)

            SectionCaption("Intent")
            Row(modifier = Modifier.fillMaxWidth()) {
                IntentMode.entries.take(3).forEach { m ->
                    PanelOption(m.title, edit.intent == m, Modifier.weight(1f)) {
                        vm.updateEdit(frame) { it.copy(intent = m, frozen = null) }
                    }
                }
            }
            Row(modifier = Modifier.fillMaxWidth()) {
                IntentMode.entries.drop(3).forEach { m ->
                    PanelOption(m.title, edit.intent == m, Modifier.weight(1f)) {
                        vm.updateEdit(frame) { it.copy(intent = m, frozen = null) }
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    onClick = {
                        val size = 0.16
                        val x = (inspectPoint.x - size / 2).coerceIn(0.0, 1.0 - size)
                        val y = (inspectPoint.y - size / 2).coerceIn(0.0, 1.0 - size)
                        vm.updateEdit(frame) { it.copy(subject = listOf(x, y, size, size), frozen = null) }
                    },
                    modifier = Modifier.weight(1f),
                ) { Text("Spot-meter at brackets", fontSize = 12.sp) }
                if (edit.subject != null) {
                    TextButton(onClick = { vm.updateEdit(frame) { it.copy(subject = null, frozen = null) } }) {
                        Text("Clear", color = FcColors.Marker)
                    }
                }
            }

            HairlineDivider()

            Row(modifier = Modifier.fillMaxWidth()) {
                Text("Axis", fontSize = 11.sp, color = FcColors.SilverDim, modifier = Modifier.weight(1.3f))
                Text("Manual", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim, modifier = Modifier.weight(1f))
                Text("Lab", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim, modifier = Modifier.weight(1f))
                Text("Total", fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(36.dp))
            }
            stock.controls.forEach { c ->
                val pinned = c in edit.pins
                val m = edit.offset(c)
                val d = edit.contribution(c, decision)
                val t = m + d
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(c.displayName, fontSize = 13.sp, modifier = Modifier.weight(1.3f))
                    Text(c.label(m), fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Silver, modifier = Modifier.weight(1f))
                    Text(c.label(d), fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim, modifier = Modifier.weight(1f))
                    Text(c.label(t), fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Marker, modifier = Modifier.weight(1f))
                    IconButton(
                        onClick = {
                            vm.updateEdit(frame) {
                                if (pinned) it.copy(pins = it.pins - c, frozen = null)
                                else it.copy(pins = it.pins + c, manual = it.manual + (c to t), frozen = null)
                            }
                        },
                        modifier = Modifier.size(36.dp),
                    ) {
                        Icon(if (pinned) Icons.Default.Lock else Icons.Default.LockOpen, "Lock", tint = if (pinned) FcColors.Marker else FcColors.SilverDim, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TestStripsSheet(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    var interval by remember { mutableStateOf(0.5) }
    var bitmaps by remember { mutableStateOf<List<Pair<Double, Bitmap?>>>(emptyList()) }
    val baseEv = edit.offset(Control.EXPOSURE)

    LaunchedEffect(interval, baseEv) {
        val offsets = listOf(-interval, 0.0, interval)
        bitmaps = offsets.map { d ->
            val target = Control.EXPOSURE.bounded(baseEv + d, baseEv)
            val trial = edit.copy(manual = edit.manual + (Control.EXPOSURE to target))
            target to vm.engine.renderThumbnail(frame, trial, vm.activeDecision, maxEdge = 400)
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel) {
        Column(modifier = Modifier.fillMaxWidth().padding(16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            PanelHeading("Test strips", "Exposure variations")
            Row(modifier = Modifier.fillMaxWidth()) {
                listOf(1.0 / 3.0 to "⅓ EV", 0.5 to "½ EV", 1.0 to "1 EV").forEach { (v, lbl) ->
                    PanelOption(lbl, abs(interval - v) < 0.01, Modifier.weight(1f)) { interval = v }
                }
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                bitmaps.forEach { (ev, bmp) ->
                    Column(
                        modifier = Modifier.weight(1f).clickable {
                            vm.updateEdit(frame) { it.copy(manual = it.manual + (Control.EXPOSURE to ev)) }
                            onDismiss()
                        },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(modifier = Modifier.fillMaxWidth().aspectRatio(0.85f).background(FcColors.Surround).border(0.5.dp, FcColors.Rule)) {
                            bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                        }
                        Spacer(Modifier.height(4.dp))
                        Text(Control.EXPOSURE.label(ev, true), fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.Ink)
                    }
                }
            }
        }
    }
}

@Composable
fun CropEditorModal(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    var fullBmp by remember { mutableStateOf<Bitmap?>(null) }
    var rawCrop by remember { mutableStateOf<List<Double>?>(null) }
    var box by remember { mutableStateOf(Framing.fromList(edit.crop)) }
    var activePreset by remember { mutableStateOf("Free") }
    var lockedRatio by remember { mutableStateOf<Double?>(null) }
    val aspect = frame.aspect

    LaunchedEffect(frame.id) {
        fullBmp = vm.engine.renderPreview(frame, edit, vm.activeDecision, maxEdge = 1080, applyCrop = false)
        rawCrop = vm.engine.readRawFraming(frame)
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(modifier = Modifier.fillMaxSize().background(Color(0xFF101012)).padding(16.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = onDismiss) { Text("Cancel", color = FcColors.Silver) }
                Text("Crop", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                TextButton(onClick = {
                    vm.updateEdit(frame) { it.copy(crop = if (box.isFull()) null else box.toList()) }
                    onDismiss()
                }) { Text("Apply", color = FcColors.Marker, fontWeight = FontWeight.SemiBold) }
            }

            Box(modifier = Modifier.fillMaxWidth().weight(1f).padding(8.dp), contentAlignment = Alignment.Center) {
                val bmp = fullBmp
                if (bmp != null) {
                    Box(
                        modifier = Modifier
                            .aspectRatio(aspect.toFloat())
                            .pointerInput(lockedRatio) {
                                detectDragGestures { change, drag ->
                                    val dx = drag.x / size.width.coerceAtLeast(1)
                                    val dy = drag.y / size.height.coerceAtLeast(1)
                                    val nx = (box.x + dx).coerceIn(0.0, 1.0 - box.w)
                                    val ny = (box.y + dy).coerceIn(0.0, 1.0 - box.h)
                                    box = box.copy(x = nx, y = ny)
                                }
                            },
                    ) {
                        Image(bmp.asImageBitmap(), null, contentScale = ContentScale.FillBounds, modifier = Modifier.fillMaxSize())
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            val rx = (box.x * size.width).toFloat()
                            val ry = (box.y * size.height).toFloat()
                            val rw = (box.w * size.width).toFloat()
                            val rh = (box.h * size.height).toFloat()
                            val mask = Path().apply {
                                fillType = PathFillType.EvenOdd
                                addRect(androidx.compose.ui.geometry.Rect(0f, 0f, size.width, size.height))
                                addRect(androidx.compose.ui.geometry.Rect(rx, ry, rx + rw, ry + rh))
                            }
                            drawPath(mask, Color.Black.copy(alpha = 0.65f))
                            drawRect(Color.White.copy(alpha = 0.9f), Offset(rx, ry), Size(rw, rh), style = Stroke(2f))
                            for (i in 1..2) {
                                val lx = rx + rw * (i / 3f)
                                val ly = ry + rh * (i / 3f)
                                drawLine(Color.White.copy(0.35f), Offset(lx, ry), Offset(lx, ry + rh), 1f)
                                drawLine(Color.White.copy(0.35f), Offset(rx, ly), Offset(rx + rw, ly), 1f)
                            }
                        }
                    }
                } else {
                    CircularProgressIndicator(color = FcColors.Marker)
                }
            }

            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp), contentPadding = PaddingValues(vertical = 8.dp)) {
                item {
                    PanelOption("Free", activePreset == "Free", Modifier.width(64.dp)) {
                        activePreset = "Free"; lockedRatio = null; box = Framing.FULL
                    }
                }
                if (rawCrop != null) {
                    item {
                        PanelOption("As shot", activePreset == "As shot", Modifier.width(74.dp)) {
                            activePreset = "As shot"
                            box = Framing.fromList(rawCrop)
                            lockedRatio = box.w / box.h
                        }
                    }
                }
                items(FilmOptions.cropPresets) { (pw, ph) ->
                    val lbl = "$pw:$ph"
                    PanelOption(lbl, activePreset == lbl, Modifier.width(62.dp)) {
                        activePreset = lbl
                        val normRatio = (pw.toDouble() / ph.toDouble()) / aspect
                        lockedRatio = normRatio
                        box = Framing.fitted(normRatio)
                    }
                }
            }

            val px = Framing.pixels(if (box.isFull()) null else box.toList(), frame.width, frame.height)
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("${px.w} × ${px.h} px", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Silver)
                Row {
                    IconButton(onClick = {
                        val flipped = (box.h / (box.w * aspect))
                        val norm = flipped / aspect
                        lockedRatio = norm
                        box = Framing.fitted(norm)
                    }) { Icon(Icons.Default.SwapHoriz, "Swap", tint = FcColors.Ink) }
                    TextButton(onClick = { box = Framing.FULL; activePreset = "Free"; lockedRatio = null }) {
                        Text("Reset", color = FcColors.Marker)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExportSheet(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var format by remember { mutableStateOf(ExportFormat.HEIC) }
    var sidecar by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel) {
        Column(modifier = Modifier.fillMaxWidth().padding(16.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            PanelHeading("Export", "${frame.width} × ${frame.height} full resolution")

            ExportFormat.entries.forEach { fmt ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(if (format == fmt) FcColors.PanelElevated else FcColors.Surround, RoundedCornerShape(4.dp))
                        .border(if (format == fmt) 1.5.dp else 0.5.dp, if (format == fmt) FcColors.Marker else FcColors.Rule, RoundedCornerShape(4.dp))
                        .clickable { format = fmt }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(fmt.label, fontWeight = FontWeight.Medium, color = FcColors.Ink)
                    Text(fmt.detail, fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
                }
            }

            SectionCaption("Save location")
            Row(modifier = Modifier.fillMaxWidth()) {
                ExportSaveDestination.entries.forEach { dest ->
                    PanelOption(dest.shortLabel, vm.exportDestination == dest, Modifier.weight(1f)) {
                        vm.setExportDest(dest)
                    }
                }
            }
            Text(
                vm.exportDestination.relativePath,
                fontSize = 10.sp,
                fontFamily = FontFamily.Monospace,
                color = FcColors.SilverDim,
            )

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("Include .film.json recipe", color = FcColors.Ink, fontSize = 14.sp)
                PanelSwitch(
                    checked = sidecar,
                    onCheckedChange = { sidecar = it },
                )
            }

            if (vm.catalog?.let { frame.isRaw(it) } == true) {
                val isCamShot = frame.name.startsWith("FC_") && frame.extension.equals("dng", ignoreCase = true)
                val origDest = if (isCamShot) FilmStoragePaths.CAMERA_RAW else FilmStoragePaths.ROLL
                val origLabel = if (isCamShot) "Camera/RAW" else "Roll"
                OutlinedButton(
                    onClick = {
                        vm.exportOriginalDng(frame, origDest)
                        onDismiss()
                    },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text("Save original uncropped RAW to $origLabel", fontSize = 12.sp, color = FcColors.Silver)
                }
            }

            if (busy) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(color = FcColors.Marker, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text("Developing full resolution…", color = FcColors.Silver, fontSize = 13.sp)
                }
            } else {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = {
                            busy = true
                            scope.launch {
                                vm.exportFrame(frame, format, sidecar)
                                    .onSuccess { res ->
                                        val uris = arrayListOf(vm.engine.shareUri(res.file))
                                        res.sidecarFile?.let { uris.add(vm.engine.shareUri(it)) }
                                        val intent = if (uris.size == 1) {
                                            Intent(Intent.ACTION_SEND).apply {
                                                type = res.actualFormat.mime
                                                putExtra(Intent.EXTRA_STREAM, uris[0])
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                        } else {
                                            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                                                type = "*/*"
                                                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                        }
                                        context.startActivity(Intent.createChooser(intent, "Share print"))
                                        onDismiss()
                                    }
                                    .onFailure { vm.showMessage(it.message ?: "Export failed.") }
                                busy = false
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) { Text("Share") }

                    Button(
                        onClick = {
                            busy = true
                            scope.launch {
                                vm.exportFrame(frame, format, sidecar)
                                    .onSuccess { res ->
                                        val destPath = vm.exportDestination.relativePath
                                        vm.engine.saveToGallery(res.file, res.actualFormat.mime, destPath)
                                        res.sidecarFile?.let { sc ->
                                            vm.editBackup.writeExportSidecar(sc.name, sc.readText())
                                        }
                                        val note = if (res.fellBackFromHeic) "Saved JPEG to $destPath (HEIC unavailable)."
                                        else "Saved ${res.actualFormat.label} to $destPath."
                                        vm.showMessage(note)
                                        onDismiss()
                                    }
                                    .onFailure { vm.showMessage(it.message ?: "Export failed.") }
                                busy = false
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = FcColors.Marker, contentColor = Color.Black),
                        modifier = Modifier.weight(1f),
                    ) { Text("Save print", fontWeight = FontWeight.SemiBold) }
                }
            }
        }
    }
}
