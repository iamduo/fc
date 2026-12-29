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
import androidx.compose.ui.draw.alpha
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
import studio.filmcomputer.android.core.RAWExposure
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
    showSettings: Boolean = false,
) {
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var tab by remember { mutableIntStateOf(if (showSettings) 1 else 0) }
    val roll = frame?.let { vm.index.rollFor(it.id) }
    var applyScopeRoll by remember { mutableStateOf(false) }
    var showUnderReview by remember(stock.id) { mutableStateOf(stock.underReview) }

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
                PanelOption("Film stock", tab == 0, Modifier.weight(1f), isTab = true) { tab = 0 }
                PanelOption("Film settings", tab == 1, Modifier.weight(1f), isTab = true) { tab = 1 }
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

                // Stock contact sheet grouped by family (Under Review collapsible)
                catalog.groupedStocks().forEach { (groupTitle, entries) ->
                    val isUnderReview = groupTitle == "Under Review"
                    if (isUnderReview) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { showUnderReview = !showUnderReview }
                                .padding(top = 6.dp, bottom = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            SectionCaption("$groupTitle (${entries.size})")
                            Text(
                                if (showUnderReview) "Hide" else "Show",
                                fontSize = 11.sp,
                                fontFamily = FontFamily.Monospace,
                                color = FcColors.Silver,
                            )
                        }
                    } else {
                        SectionCaption(groupTitle, Modifier.padding(top = 4.dp))
                    }
                    if (!isUnderReview || showUnderReview) {
                        val subSections = if (isUnderReview) {
                            catalog.underReviewSubgroups().map { (cat, sub) ->
                                "${cat.title.uppercase()} (${sub.size})" to sub
                            }
                        } else {
                            listOf(null to entries)
                        }
                        subSections.forEach { (subTitle, subEntries) ->
                            if (subTitle != null) {
                                Text(
                                    subTitle,
                                    fontSize = 9.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 1.0.sp,
                                    color = FcColors.SilverDim,
                                    modifier = Modifier.padding(top = 6.dp, bottom = 2.dp),
                                )
                            }
                            subEntries.chunked(2).forEach { row ->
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
                                                    .background(
                                                        if (selected) FcColors.Marker else Color.White.copy(alpha = 0.22f),
                                                        androidx.compose.foundation.shape.CircleShape,
                                                    ),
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
                // Film settings tab
                if (frame == null && isRaw) {
                    RawExposureControls(
                        edit = edit,
                        cameraEV = null,
                        hasToneCurve = false,
                        compensation = null,
                        showDetails = false,
                        onSelectMode = { mode -> onUpdateEdit { it.selectRawExposure(mode) } },
                        onToggleAuto = { on -> onUpdateEdit { it.withAutoExposure(on) } },
                    )
                    HairlineDivider()
                }
                if (stock.id == "neutral") {
                    Text("Select a film stock to adjust grain, halation, diffusion, and filters.", color = FcColors.Silver)
                } else {
                    val isDefault = edit.finish == Finish() && edit.lens == null && !edit.oneLight &&
                        (frame != null || stock.overridePaper(edit.paper, catalog) == null) && !edit.stockGrain
                    PanelHeading(
                        title = "Film settings",
                        caption = edit.stockName(catalog),
                        trailing = {
                            if (!isDefault) {
                                TextButton(onClick = {
                                    onUpdateEdit {
                                        it.copy(finish = Finish(), oneLight = false, stockGrain = false,
                                            paper = if (frame == null) null else it.paper).withLens(null)
                                    }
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

                    // Camera still needs an output selector before capture.
                    if (stock.paper && frame == null) {
                        val activePaper = stock.effectivePaper(edit.paper, catalog)
                        SectionCaption("Output")
                        Column(modifier = Modifier.fillMaxWidth()) {
                            PrintPaper.entries.chunked(2).forEach { row ->
                                Row(modifier = Modifier.fillMaxWidth()) {
                                    row.forEach { p ->
                                        PanelOption(p.label, activePaper == p.code, Modifier.weight(1f)) {
                                            onUpdateEdit { it.selectOutput(stock, p) }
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
fun RawExposureControls(
    edit: Edit,
    cameraEV: Double?,
    hasToneCurve: Boolean,
    compensation: Double?,
    showDetails: Boolean,
    onSelectMode: (RAWExposure) -> Unit,
    onToggleAuto: (Boolean) -> Unit,
) {
    var showRawDetails by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (edit.autoExposure) 0.5f else 1f),
        ) {
            RAWExposure.entries.forEach { option ->
                PanelOption(
                    title = option.title,
                    selected = edit.rawExposure == option,
                    modifier = Modifier.weight(1f),
                    enabled = !edit.autoExposure,
                ) { onSelectMode(option) }
            }
        }
        AutoExposureControl(edit.autoExposure, onToggleAuto)
        val caption = if (showDetails) {
            edit.rawExposure.caption(auto = edit.autoExposure, cameraEV = cameraEV, toneCurve = hasToneCurve)
        } else {
            when {
                edit.autoExposure -> "Auto meters the scene before your manual adjustment."
                edit.rawExposure == RAWExposure.LINEAR -> "0 EV uses the linear RAW levels."
                else -> "Uses each DNG’s camera exposure baseline."
            }
        }
        Text(caption, fontSize = 12.sp, color = FcColors.Silver)
        if (showDetails) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showRawDetails = !showRawDetails }
                    .padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text("RAW details", fontSize = 12.sp, fontWeight = FontWeight.Medium, color = FcColors.Ink)
                Text(
                    if (showRawDetails) "Hide" else "Show",
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
                )
            }
            if (showRawDetails) {
                Text(
                    edit.rawExposure.details(
                        auto = edit.autoExposure,
                        cameraEV = cameraEV,
                        compensation = compensation,
                        toneCurve = hasToneCurve,
                    ),
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
                )
            }
        }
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
    var compareAll by remember { mutableStateOf(false) }
    var probeIdx by remember { mutableIntStateOf(5) } // 450 nm

    fun seriesFor(lf: LensFilter): List<Double> = List(31) { i ->
        when {
            showDensity && compensated -> lf.compDensity(i)
            showDensity -> lf.density10nm[i]
            compensated -> lf.compTransmittance(i)
            else -> lf.rawTransmittance(i)
        }
    }
    val values = seriesFor(selected)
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

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                PanelOption("Raw", !compensated, Modifier.weight(1f)) { compensated = false }
                PanelOption("Comp", compensated, Modifier.weight(1f)) { compensated = true }
                PanelOption("%T", !showDensity, Modifier.weight(1f)) { showDensity = false }
                PanelOption("Density", showDensity, Modifier.weight(1f)) { showDensity = true }
                PanelOption("All 7", compareAll, Modifier.weight(1f)) { compareAll = !compareAll }
            }

            val allCurves = if (compareAll) {
                LensFilter.entries.filter { it != selected }.map(::seriesFor) + listOf(values)
            } else {
                listOf(values)
            }
            val curveColors = if (compareAll) {
                List(LensFilter.entries.size - 1) { FcColors.Silver.copy(alpha = 0.32f) } + listOf(FcColors.CurveAmber)
            } else {
                listOf(FcColors.CurveAmber)
            }
            SpectralCurveCanvas(
                curves = allCurves,
                colors = curveColors,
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
            PrecisionScaleTrack(
                value = probeIdx.toFloat(),
                minVal = 0f,
                maxVal = 30f,
                defaultVal = 5f,
                majorCount = 6,
                minorPerMajor = 5,
                step = 1f,
                onChange = { probeIdx = it.roundToInt().coerceIn(0, 30) },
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
                                .proofBorder(isSel),
                        ) {
                            v.bitmap?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                        }
                        Text(String.format(Locale.US, "%+.1f", v.value), fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = if (isSel) FcColors.Marker else FcColors.SilverDim)
                    }
                }
            }

            if (axis != null) {
                val cur = changes[axisKey] ?: 0.0
                PrecisionScaleTrack(
                    value = cur.toFloat(),
                    minVal = axis.lo.toFloat(),
                    maxVal = axis.hi.toFloat(),
                    defaultVal = 0f,
                    majorCount = 4,
                    minorPerMajor = 5,
                    step = axis.step.toFloat(),
                    onChange = {
                        val snapped = ((it / axis.step).roundToInt() * axis.step).coerceIn(axis.lo, axis.hi)
                        if (abs(snapped) < 1e-6) changes.remove(axisKey) else changes[axisKey] = snapped
                    },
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
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp).padding(bottom = 24.dp),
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
                if (c == Control.EXPOSURE) SectionCaption("Develop")
                if (c == Control.PAPER) SectionCaption("Output")
                if (stock.slide && c == Control.WARMTH) SectionCaption("Advanced Film Calibration")
                val pinned = c in edit.pins
                val m = edit.offset(c)
                val d = edit.contribution(c, decision)
                val t = m + d
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stock.controlTitle(c, edit), fontSize = 12.sp, lineHeight = 15.sp, modifier = Modifier.weight(1.3f))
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
            PanelHeading("Test strips", "Film exposure variations")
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
        Column(modifier = Modifier.fillMaxSize().background(FcColors.Surround).padding(16.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = onDismiss) { Text("Cancel", color = FcColors.Silver) }
                Text("Crop", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                TextButton(onClick = {
                    vm.updateEdit(frame) { it.copy(crop = if (box.isFull()) null else box.toList()) }
                    onDismiss()
                }) { Text("Apply", color = FcColors.Marker, fontWeight = FontWeight.SemiBold) }
            }
            HairlineDivider()

            Box(modifier = Modifier.fillMaxWidth().weight(1f).padding(8.dp), contentAlignment = Alignment.Center) {
                val bmp = fullBmp
                if (bmp != null) {
                    Box(
                        modifier = Modifier
                            .aspectRatio(aspect.toFloat())
                            .pointerInput(lockedRatio) {
                                // Active handle: 0..3 = TL/TR/BL/BR corners, 4..7 = L/R/T/B edges, 8 = move interior
                                var mode = -1
                                var startBox = box
                                var accumX = 0f
                                var accumY = 0f
                                detectDragGestures(
                                    onDragStart = { pt ->
                                        startBox = box
                                        accumX = 0f
                                        accumY = 0f
                                        val w = size.width.toFloat().coerceAtLeast(1f)
                                        val h = size.height.toFloat().coerceAtLeast(1f)
                                        val rx = (box.x * w).toFloat()
                                        val ry = (box.y * h).toFloat()
                                        val rw = (box.w * w).toFloat()
                                        val rh = (box.h * h).toFloat()
                                        val hit = 26.dp.toPx()
                                        val corners = listOf(
                                            Offset(rx, ry), Offset(rx + rw, ry),
                                            Offset(rx, ry + rh), Offset(rx + rw, ry + rh),
                                        )
                                        val edges = listOf(
                                            Offset(rx, ry + rh / 2f), Offset(rx + rw, ry + rh / 2f),
                                            Offset(rx + rw / 2f, ry), Offset(rx + rw / 2f, ry + rh),
                                        )
                                        val bestCorner = corners.indices.minByOrNull { kotlin.math.hypot(pt.x - corners[it].x, pt.y - corners[it].y) }
                                        val bestEdge = edges.indices.minByOrNull { kotlin.math.hypot(pt.x - edges[it].x, pt.y - edges[it].y) }
                                        mode = when {
                                            bestCorner != null && kotlin.math.hypot(pt.x - corners[bestCorner].x, pt.y - corners[bestCorner].y) <= hit -> bestCorner
                                            bestEdge != null && kotlin.math.hypot(pt.x - edges[bestEdge].x, pt.y - edges[bestEdge].y) <= hit -> 4 + bestEdge
                                            pt.x in rx..(rx + rw) && pt.y in ry..(ry + rh) -> 8
                                            else -> 8
                                        }
                                    },
                                    onDrag = { change, drag ->
                                        change.consume()
                                        accumX += drag.x
                                        accumY += drag.y
                                        val w = size.width.toDouble().coerceAtLeast(1.0)
                                        val h = size.height.toDouble().coerceAtLeast(1.0)
                                        val dx = accumX / w
                                        val dy = accumY / h
                                        val b = startBox
                                        if (mode == 8) {
                                            box = b.copy(
                                                x = (b.x + dx).coerceIn(0.0, 1.0 - b.w),
                                                y = (b.y + dy).coerceIn(0.0, 1.0 - b.h),
                                            )
                                        } else if (mode in 0..3) {
                                            val left = mode % 2 == 0
                                            val top = mode < 2
                                            val limitX = if (left) b.x + b.w else 1.0 - b.x
                                            val limitY = if (top) b.y + b.h else 1.0 - b.y
                                            var nw = (b.w + if (left) -dx else dx).coerceIn(0.04, limitX)
                                            var nh = (b.h + if (top) -dy else dy).coerceIn(0.04, limitY)
                                            val r = lockedRatio
                                            if (r != null) {
                                                nw = min(limitX, min(limitY * r, if (abs(accumX) >= abs(accumY)) nw else nh * r)).coerceAtLeast(0.04)
                                                nh = nw / r
                                            }
                                            box = NormRect(
                                                x = if (left) max(0.0, b.x + b.w - nw) else b.x,
                                                y = if (top) max(0.0, b.y + b.h - nh) else b.y,
                                                w = nw,
                                                h = nh,
                                            )
                                        } else if (mode in 4..7) {
                                            val r = lockedRatio
                                            when (mode) {
                                                4 -> { // Left edge
                                                    val maxW = b.x + b.w
                                                    var nw = (b.w - dx).coerceIn(0.04, maxW)
                                                    var nh = b.h
                                                    var ny = b.y
                                                    if (r != null) {
                                                        nw = min(nw, 1.0 * r)
                                                        nh = (nw / r).coerceIn(0.04, 1.0)
                                                        nw = nh * r
                                                        ny = (b.y + (b.h - nh) / 2.0).coerceIn(0.0, 1.0 - nh)
                                                    }
                                                    box = NormRect(max(0.0, b.x + b.w - nw), ny, nw, nh)
                                                }
                                                5 -> { // Right edge
                                                    val maxW = 1.0 - b.x
                                                    var nw = (b.w + dx).coerceIn(0.04, maxW)
                                                    var nh = b.h
                                                    var ny = b.y
                                                    if (r != null) {
                                                        nw = min(nw, 1.0 * r)
                                                        nh = (nw / r).coerceIn(0.04, 1.0)
                                                        nw = nh * r
                                                        ny = (b.y + (b.h - nh) / 2.0).coerceIn(0.0, 1.0 - nh)
                                                    }
                                                    box = NormRect(b.x, ny, nw, nh)
                                                }
                                                6 -> { // Top edge
                                                    val maxH = b.y + b.h
                                                    var nh = (b.h - dy).coerceIn(0.04, maxH)
                                                    var nw = b.w
                                                    var nx = b.x
                                                    if (r != null) {
                                                        nh = min(nh, 1.0 / r)
                                                        nw = (nh * r).coerceIn(0.04, 1.0)
                                                        nh = nw / r
                                                        nx = (b.x + (b.w - nw) / 2.0).coerceIn(0.0, 1.0 - nw)
                                                    }
                                                    box = NormRect(nx, max(0.0, b.y + b.h - nh), nw, nh)
                                                }
                                                else -> { // Bottom edge
                                                    val maxH = 1.0 - b.y
                                                    var nh = (b.h + dy).coerceIn(0.04, maxH)
                                                    var nw = b.w
                                                    var nx = b.x
                                                    if (r != null) {
                                                        nh = min(nh, 1.0 / r)
                                                        nw = (nh * r).coerceIn(0.04, 1.0)
                                                        nh = nw / r
                                                        nx = (b.x + (b.w - nw) / 2.0).coerceIn(0.0, 1.0 - nw)
                                                    }
                                                    box = NormRect(nx, b.y, nw, nh)
                                                }
                                            }
                                        }
                                    },
                                )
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
                            drawRect(Color.White.copy(alpha = 0.88f), Offset(rx, ry), Size(rw, rh), style = Stroke(1.5.dp.toPx()))
                            for (i in 1..2) {
                                val lx = rx + rw * (i / 3f)
                                val ly = ry + rh * (i / 3f)
                                drawLine(Color.White.copy(0.35f), Offset(lx, ry), Offset(lx, ry + rh), 1f)
                                drawLine(Color.White.copy(0.35f), Offset(rx, ly), Offset(rx + rw, ly), 1f)
                            }
                            // Corner handles
                            val cr = 5.dp.toPx()
                            for (pt in listOf(Offset(rx, ry), Offset(rx + rw, ry), Offset(rx, ry + rh), Offset(rx + rw, ry + rh))) {
                                drawCircle(Color.White, radius = cr, center = pt)
                                drawCircle(Color.Black.copy(0.45f), radius = cr, center = pt, style = Stroke(1.dp.toPx()))
                            }
                            // Side midpoint bars
                            val barLen = 14.dp.toPx()
                            val barThick = 2.5.dp.toPx()
                            drawLine(Color.White, Offset(rx + rw / 2f - barLen / 2f, ry), Offset(rx + rw / 2f + barLen / 2f, ry), barThick)
                            drawLine(Color.White, Offset(rx + rw / 2f - barLen / 2f, ry + rh), Offset(rx + rw / 2f + barLen / 2f, ry + rh), barThick)
                            drawLine(Color.White, Offset(rx, ry + rh / 2f - barLen / 2f), Offset(rx, ry + rh / 2f + barLen / 2f), barThick)
                            drawLine(Color.White, Offset(rx + rw, ry + rh / 2f - barLen / 2f), Offset(rx + rw, ry + rh / 2f + barLen / 2f), barThick)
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
            val isSquare = abs(box.w * aspect - box.h) < 0.001
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("${px.w} × ${px.h} px", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Silver)
                Row {
                    IconButton(
                        enabled = !isSquare,
                        onClick = {
                            val flipped = box.h / (box.w * aspect)
                            val matched = FilmOptions.cropPresets.firstOrNull { (pw, ph) ->
                                abs(pw.toDouble() / ph.toDouble() - flipped) < 0.0005 ||
                                    abs(ph.toDouble() / pw.toDouble() - flipped) < 0.0005
                            }
                            activePreset = when {
                                matched != null && abs(matched.first.toDouble() / matched.second.toDouble() - flipped) < 0.0005 -> "${matched.first}:${matched.second}"
                                matched != null -> "${matched.second}:${matched.first}"
                                else -> String.format(Locale.US, "%.2f:1", flipped)
                            }
                            val norm = flipped / aspect
                            lockedRatio = norm
                            box = Framing.fitted(norm)
                        },
                    ) { Icon(Icons.Default.SwapHoriz, "Swap", tint = if (isSquare) FcColors.SilverDim.copy(0.4f) else FcColors.Ink) }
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
    var outputEdge by remember { mutableStateOf(0) }
    var quality by remember { mutableStateOf(96) }
    var preserveMetadata by remember { mutableStateOf(true) }
    var sidecar by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    val cropPx = Framing.pixels(edit.crop, frame.width, frame.height)
    val longEdge = kotlin.math.max(cropPx.w, cropPx.h)
    val outW = if (outputEdge > 0 && longEdge > outputEdge) kotlin.math.max(1, kotlin.math.round(cropPx.w * outputEdge.toDouble() / longEdge).toInt()) else cropPx.w
    val outH = if (outputEdge > 0 && longEdge > outputEdge) kotlin.math.max(1, kotlin.math.round(cropPx.h * outputEdge.toDouble() / longEdge).toInt()) else cropPx.h

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FcColors.Panel) {
        Column(modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            PanelHeading("Export", "$outW × $outH px")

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

            SectionCaption("Long edge")
            val edgeOptions = listOf(0 to "Orig", 4096 to "4096", 3000 to "3000", 2048 to "2048", 1600 to "1600", 1080 to "1080")
            Row(modifier = Modifier.fillMaxWidth()) {
                edgeOptions.forEach { (edgeVal, label) ->
                    PanelOption(label, outputEdge == edgeVal, Modifier.weight(1f)) {
                        outputEdge = edgeVal
                    }
                }
            }

            if (format == ExportFormat.JPEG || format == ExportFormat.HEIC) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    SectionCaption("${format.label} quality")
                    Text("$quality%", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Marker)
                }
                Slider(
                    value = quality.toFloat(),
                    onValueChange = { quality = kotlin.math.round(it).toInt().coerceIn(60, 100) },
                    valueRange = 60f..100f,
                    colors = SliderDefaults.colors(thumbColor = FcColors.Marker, activeTrackColor = FcColors.Marker),
                )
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
                Text("Preserve EXIF metadata", color = FcColors.Ink, fontSize = 14.sp)
                PanelSwitch(
                    checked = preserveMetadata,
                    onCheckedChange = { preserveMetadata = it },
                )
            }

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
                                vm.exportFrame(frame, format, sidecar, outputEdge, quality, preserveMetadata)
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
                                vm.exportFrame(frame, format, sidecar, outputEdge, quality, preserveMetadata)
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
