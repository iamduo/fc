package studio.filmcomputer.android.ui

import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.LockOpen
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Science
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.core.BWContrastFilter
import studio.filmcomputer.android.core.BWPaperTone
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.CropGeometry
import studio.filmcomputer.android.core.DevProcessMode
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.EnlargerBurn
import studio.filmcomputer.android.core.ExportFormat
import studio.filmcomputer.android.core.ExportSaveDestination
import studio.filmcomputer.android.core.FilmOptions
import studio.filmcomputer.android.core.FilmStoragePaths
import studio.filmcomputer.android.core.Finish
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.IntentMode
import studio.filmcomputer.android.core.LensFilter
import studio.filmcomputer.android.core.LensGlassMode
import studio.filmcomputer.android.core.NormRect
import studio.filmcomputer.android.core.OutputColorSpace
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.RAWExposure
import studio.filmcomputer.android.core.SceneLightPrior
import studio.filmcomputer.android.core.Stock
import studio.filmcomputer.android.core.StockLabVariation
import studio.filmcomputer.android.core.VirtualStock
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

private enum class VaultFamilyFilter(val label: String) {
    ALL("All"),
    NEGATIVE("Negative"),
    CINEMA("Cinema"),
    REVERSAL("Reversal"),
    BW("B&W"),
    INSTANT("Instant"),
    UNDER_REVIEW("Review"),
}

private fun Stock.isCinemaStock(): Boolean =
    defaultPaper == "kodak_2383" || hasOneLightEnlarger ||
        id.lowercase().let { it.contains("vision3") || it.contains("eterna") || it.contains("5247") || it.contains("exr") }

private fun Stock.processMediumTag(edit: Edit?, catalog: studio.filmcomputer.android.core.Catalog): String = when {
    id == "neutral" -> "LINEAR SRGB"
    id == "natural" -> "NATURAL 2D"
    isBW -> "B&W SHEET"
    slide -> if (edit?.slideView == "lightbox") "D50 LIGHTBOX" else "E-6 LAB SCAN"
    instant -> "PEEL-APART"
    paper -> PrintPaper.fromCode(effectivePaper(edit?.paper, catalog))?.badge?.uppercase() ?: "ENDURA"
    else -> family.uppercase()
}

internal fun PrintPaper.processSpec(): Pair<String, String> = when (this) {
    PrintPaper.ENDURA -> "RA-4 CHROMOGENIC" to "Kodak Professional silver-halide optical print"
    PrintPaper.CRYSTAL_ARCHIVE -> "RA-4 SILVER HALIDE" to "Fujicolor Crystal Archive Type II luster print"
    PrintPaper.KODAK_2383 -> "ECP-2 PRINT STOCK" to "2383 motion picture print contrast & blacks"
    PrintPaper.LAB_SCAN_M -> "DIRECT SCANNER" to "Minilab Frontier / Noritsu direct negative scan"
    PrintPaper.DRUM_SCAN -> "PMT DRUM SCAN" to "4×5 fluid-mount PMT drum scanner (extended latitude)"
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OutputPickerSheet(
    stock: Stock,
    edit: Edit,
    stockName: String,
    onSelectPaper: (PrintPaper) -> Unit,
    onSelectSlideView: ((String) -> Unit)? = null,
    onCompare: (() -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = palette.rail,
        contentColor = palette.ink,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            OpticalSectionHeader(
                index = "01",
                title = "Output medium",
                trailing = if (stock.slide) "E-6 REVERSAL" else "NEGATIVE PRINT",
            )
            PanelHeading(
                title = if (stock.slide) "Slide Viewing" else "Print & Scan Medium",
                caption = stockName.uppercase(),
            )

            if (stock.slide) {
                val modes = listOf(
                    Triple("lightbox", "Lightbox", "D50 TRANSMISSIVE · 5000K viewing table projection"),
                    Triple("lab_scan", "Lab Scan", "E-6 POSITIVE SCAN · Reflective print & digital finish curve"),
                )
                modes.forEach { (code, title, spec) ->
                    val active = edit.slideView == code
                    val shape = RoundedCornerShape(8.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(shape)
                            .background(if (active) palette.elev else palette.surface)
                            .border(if (active) 1.3.dp else 1.dp, if (active) palette.invBg else palette.line, shape)
                            .semantics { selected = active }
                            .clickable(role = Role.RadioButton) {
                                onSelectSlideView?.invoke(code)
                                onDismiss()
                            }
                            .padding(horizontal = 12.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .width(3.dp)
                                .height(32.dp)
                                .clip(CircleShape)
                                .background(if (active) palette.signal else palette.lineStrong),
                        )
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                title,
                                fontSize = 14.5.sp,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                color = palette.ink,
                            )
                            Text(
                                spec,
                                fontSize = 10.sp,
                                fontFamily = FontFamily.Monospace,
                                color = if (active) palette.signal else palette.ink2,
                            )
                        }
                        if (active) {
                            Box(Modifier.size(7.dp).clip(CircleShape).background(palette.signal))
                        }
                    }
                }
            } else {
                val active = PrintPaper.fromCode(edit.scanOutputId(stock))
                PrintPaper.entries.forEach { paper ->
                    val isSelected = active == paper
                    val (processTag, detail) = paper.processSpec()
                    val shape = RoundedCornerShape(8.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(shape)
                            .background(if (isSelected) palette.elev else palette.surface)
                            .border(if (isSelected) 1.3.dp else 1.dp, if (isSelected) palette.invBg else palette.line, shape)
                            .semantics { selected = isSelected }
                            .clickable(role = Role.RadioButton) {
                                onSelectPaper(paper)
                                onDismiss()
                            }
                            .padding(horizontal = 12.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .width(3.dp)
                                .height(36.dp)
                                .clip(CircleShape)
                                .background(if (isSelected) palette.signal else palette.lineStrong),
                        )
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(7.dp),
                            ) {
                                Text(
                                    paper.label,
                                    fontSize = 14.5.sp,
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                                    color = palette.ink,
                                )
                                Text(
                                    processTag,
                                    fontSize = 8.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 0.6.sp,
                                    color = if (isSelected) palette.signal else palette.ink3,
                                )
                            }
                            Text(
                                detail,
                                fontSize = 11.sp,
                                color = palette.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(5.dp))
                                .background(if (isSelected) palette.invBg else palette.rail)
                                .border(1.dp, if (isSelected) palette.invBg else palette.line, RoundedCornerShape(5.dp))
                                .padding(horizontal = 7.dp, vertical = 3.dp),
                        ) {
                            Text(
                                paper.badge.uppercase(),
                                fontSize = 8.5.sp,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.SemiBold,
                                color = if (isSelected) palette.invInk else palette.ink2,
                            )
                        }
                    }
                }

                if (onCompare != null) {
                    HairlineDivider(Modifier.padding(vertical = 2.dp))
                    val shape = RoundedCornerShape(8.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("compare-outputs")
                            .clip(shape)
                            .background(palette.invBg)
                            .clickable(role = Role.Button) {
                                onDismiss()
                                onCompare()
                            }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        Icon(Icons.Default.GridView, null, tint = palette.invInk, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(
                            "Compare 5 Outputs",
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = palette.invInk,
                        )
                    }
                }
            }
        }
    }
}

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
    val palette = LocalOpticalPalette.current
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var tab by remember { mutableIntStateOf(if (showSettings) 1 else 0) }
    val roll = frame?.let { vm.index.rollFor(it.id) }
    var applyScopeRoll by remember { mutableStateOf(false) }
    var familyFilter by remember { mutableStateOf(VaultFamilyFilter.ALL) }
    var showUnderReview by remember(stock.id) { mutableStateOf(stock.underReview) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = palette.rail,
        contentColor = palette.ink,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            OpticalSegmentedBar(
                labels = listOf("Emulsion Vault", "Film Settings"),
                selectedIndex = tab,
                onSelect = { tab = it },
            )

            if (tab == 0) {
                OpticalSectionHeader(
                    index = "01",
                    title = "Emulsion vault",
                    trailing = "${catalog.stocks.size} STOCKS · 81λ",
                )

                // Active stock telemetry summary card (Version, Lab Balance, Medium)
                val activeShape = RoundedCornerShape(8.dp)
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(activeShape)
                        .background(palette.surface)
                        .border(1.dp, palette.lineStrong, activeShape)
                        .padding(11.dp),
                    verticalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        ArchivalRebateBadge(stock = stock, compact = true, highlighted = true)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Box(Modifier.size(6.dp).clip(CircleShape).background(palette.signal))
                                Text(
                                    "LOADED EMULSION",
                                    fontSize = 8.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 0.9.sp,
                                    color = palette.signal,
                                )
                            }
                            Text(
                                edit.stockName(catalog),
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                                letterSpacing = (-0.3).sp,
                                color = palette.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                "${stock.family.uppercase()} · ${stock.processMediumTag(edit, catalog)}",
                                fontSize = 9.sp,
                                fontFamily = FontFamily.Monospace,
                                letterSpacing = 0.7.sp,
                                color = palette.ink2,
                            )
                        }
                    }

                    OpticalLedger(
                        entries = listOf(
                            OpticalLedgerEntry("Version", stock.revision.uppercase().ifBlank { "STD" }),
                            OpticalLedgerEntry(
                                "Lab balance",
                                if (edit.oneLight) "One-light" else "Balanced",
                                emphasized = edit.oneLight,
                                valueColor = if (edit.oneLight) palette.signal else palette.ink,
                            ),
                            OpticalLedgerEntry("Gate", "${edit.finish.gateMm.toInt()} MM"),
                        ),
                    )
                }

                if (roll != null) {
                    val rollStockIdx = catalog.indexOfStock(roll.stockId)
                    OpticalSegmentedBar(
                        labels = listOf("This frame", "Roll default"),
                        selectedIndex = if (applyScopeRoll) 1 else 0,
                        onSelect = { applyScopeRoll = it == 1 },
                    )
                    if (edit.individualStock && edit.index != rollStockIdx) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                            OpticalPill(
                                text = "Use roll stock",
                                active = false,
                                onClick = {
                                    onUpdateEdit {
                                        it.copy(
                                            index = rollStockIdx, individualStock = false, virtual = null, paper = null, frozen = null,
                                            highlightRecovery = true, asymmetricDir = true, twoPopGrain = true, bayerChromaClean = true,
                                        )
                                    }
                                },
                                modifier = Modifier.weight(1f).height(34.dp),
                            )
                            OpticalPill(
                                text = "Make roll default",
                                active = false,
                                onClick = { vm.setRollStock(roll.id, stock.id, applyToAll = false) },
                                modifier = Modifier.weight(1f).height(34.dp),
                            )
                        }
                    }
                }

                // Family filter pills
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(VaultFamilyFilter.entries) { f ->
                        OpticalPill(
                            text = f.label,
                            active = familyFilter == f,
                            onClick = {
                                familyFilter = f
                                if (f == VaultFamilyFilter.UNDER_REVIEW) showUnderReview = true
                            },
                        )
                    }
                }

                @Composable
                fun StockVaultRow(idx: Int, s: Stock) {
                    val selected = edit.index == idx && edit.virtual == null
                    val meta = remember(s.id, palette.mode) { stockRebateMeta(s, palette) }
                    val shape = RoundedCornerShape(8.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(shape)
                            .background(if (selected) palette.elev else palette.surface)
                            .border(
                                width = if (selected) 1.3.dp else 1.dp,
                                color = if (selected) palette.invBg else palette.line,
                                shape = shape,
                            )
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
                                            highlightRecovery = true,
                                            asymmetricDir = true,
                                            twoPopGrain = true,
                                            bayerChromaClean = true,
                                        )
                                    }
                                }
                            }
                            .padding(horizontal = 9.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        ArchivalRebateBadge(stock = s, compact = true, highlighted = selected)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    s.name,
                                    fontSize = 14.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                    letterSpacing = (-0.25).sp,
                                    color = palette.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                if (s.underReview) {
                                    Text(
                                        "REVIEW",
                                        fontSize = 7.5.sp,
                                        fontFamily = FontFamily.Monospace,
                                        color = palette.ink3,
                                    )
                                }
                            }
                            Text(
                                "${meta.chemistry} · ${meta.illuminant} · ${s.processMediumTag(if (selected) edit else null, catalog)}",
                                fontSize = 8.5.sp,
                                fontFamily = FontFamily.Monospace,
                                letterSpacing = 0.65.sp,
                                color = if (selected) palette.signal else palette.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (selected) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Box(Modifier.size(6.dp).clip(CircleShape).background(palette.signal))
                                Text(
                                    "ACTIVE",
                                    fontSize = 8.sp,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = FontWeight.SemiBold,
                                    letterSpacing = 0.8.sp,
                                    color = palette.signal,
                                )
                            }
                        } else {
                            Box(
                                modifier = Modifier
                                    .width(2.5.dp)
                                    .height(26.dp)
                                    .clip(CircleShape)
                                    .background(meta.edgeColor.copy(alpha = 0.55f)),
                            )
                        }
                    }
                }

                // Archival Emulsion Vault list grouped by family / filter
                val indexedAll = remember(catalog) { catalog.stocks.mapIndexed { idx, s -> idx to s } }
                when (familyFilter) {
                    VaultFamilyFilter.ALL -> {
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
                                        if (showUnderReview) "HIDE" else "SHOW",
                                        fontSize = 9.5.sp,
                                        fontFamily = FontFamily.Monospace,
                                        letterSpacing = 0.9.sp,
                                        color = palette.signal,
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
                                            fontSize = 8.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            fontFamily = FontFamily.Monospace,
                                            letterSpacing = 1.0.sp,
                                            color = palette.ink3,
                                            modifier = Modifier.padding(top = 4.dp, bottom = 2.dp),
                                        )
                                    }
                                    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                        subEntries.forEach { (idx, s) -> StockVaultRow(idx, s) }
                                    }
                                }
                            }
                        }
                    }
                    VaultFamilyFilter.UNDER_REVIEW -> {
                        catalog.underReviewSubgroups().forEach { (cat, sub) ->
                            SectionCaption("${cat.title} (${sub.size})", Modifier.padding(top = 4.dp))
                            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                sub.forEach { (idx, s) -> StockVaultRow(idx, s) }
                            }
                        }
                    }
                    else -> {
                        val filtered = indexedAll.filter { (_, s) ->
                            when (familyFilter) {
                                VaultFamilyFilter.NEGATIVE -> s.paper && !s.isCinemaStock()
                                VaultFamilyFilter.CINEMA -> s.isCinemaStock()
                                VaultFamilyFilter.REVERSAL -> s.slide
                                VaultFamilyFilter.BW -> s.isBW
                                VaultFamilyFilter.INSTANT -> s.instant
                                else -> true
                            }
                        }
                        if (filtered.isEmpty()) {
                            Text("No stocks in this family.", fontSize = 12.sp, color = palette.ink2)
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                filtered.forEach { (idx, s) -> StockVaultRow(idx, s) }
                            }
                        }
                    }
                }

                if (vm.virtualStocks.isNotEmpty()) {
                    OpticalSectionHeader("02", "Virtual emulsions", "${vm.virtualStocks.size} SAVED", modifier = Modifier.padding(top = 4.dp))
                    vm.virtualStocks.forEach { vs ->
                        val parentIdx = catalog.stocks.indexOfFirst { it.parent == vs.parent }.coerceAtLeast(0)
                        val selected = edit.virtual?.fingerprint == vs.fingerprint
                        val shape = RoundedCornerShape(8.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(if (selected) palette.elev else palette.surface)
                                .border(if (selected) 1.3.dp else 1.dp, if (selected) palette.invBg else palette.line, shape)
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
                                Text(vs.name, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                                Text(
                                    "${vs.parent.uppercase()} · ${vs.changes.size} CHANGES",
                                    fontSize = 9.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (selected) palette.signal else palette.ink2,
                                )
                            }
                            IconButton(onClick = { vm.deleteVirtualStock(vs) }, modifier = Modifier.size(28.dp)) {
                                Icon(Icons.Default.Close, "Delete", tint = palette.ink3, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }

                if (onOpenStockLab != null && stock.axes != null) {
                    Button(
                        onClick = onOpenStockLab,
                        colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                        shape = RoundedCornerShape(7.dp),
                        modifier = Modifier.fillMaxWidth().height(42.dp),
                    ) {
                        Icon(Icons.Default.Science, null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Open Stock Lab ↗", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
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
                        onToggleBradford = { on -> onUpdateEdit { it.copy(rawBradford = on) } },
                        onChangeLensShading = { v -> onUpdateEdit { it.copy(lensShading = v) } },
                    )
                    HairlineDivider()
                }
                if (stock.id == "neutral") {
                    Text("Select a film stock to adjust grain, halation, diffusion, and filters.", color = palette.ink2)
                } else if (stock.id == "natural") {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        OpticalSectionHeader(
                            index = "01",
                            title = "Natural 2D color space",
                            trailing = edit.outputSpace?.title ?: "sRGB",
                            trailingAccent = edit.outputSpace != null,
                        )
                        Text(
                            "BT.2020 2D chromaticity remap with exposure-scaled shadow desaturation and luminous highlight headroom.",
                            fontSize = 12.sp,
                            color = palette.ink2,
                            lineHeight = 17.sp,
                        )
                        val spaces = listOf<Pair<String, OutputColorSpace?>>(
                            "sRGB" to null,
                            "P3" to OutputColorSpace.DISPLAY_P3,
                            "EDR 2.5×" to OutputColorSpace.EDR_2_5,
                            "EDR 4×" to OutputColorSpace.EDR_4_0,
                        )
                        OpticalSegmentedBar(
                            labels = spaces.map { it.first },
                            selectedIndex = spaces.indexOfFirst { it.second == edit.outputSpace }.coerceAtLeast(0),
                            onSelect = { idx -> onUpdateEdit { it.copy(outputSpace = spaces[idx].second) } },
                        )
                    }
                } else {
                    val isDefault = edit.finish == Finish() && edit.lens == null && !edit.oneLight &&
                        (frame != null || stock.overridePaper(edit.paper, catalog) == null) && !edit.stockGrain
                    PanelHeading(
                        title = "Film settings",
                        caption = edit.stockName(catalog).uppercase(),
                        trailing = {
                            if (!isDefault) {
                                TextButton(onClick = {
                                    onUpdateEdit {
                                        it.copy(
                                            finish = Finish(), oneLight = false, stockGrain = false,
                                            paper = if (frame == null) null else it.paper,
                                        ).withLens(null)
                                    }
                                }) { Text("RESET", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.signal) }
                            }
                        },
                    )

                    // Interactive machined bayonet mount + live optical path
                    SpectralFiltersMount(
                        mounted = edit.lens,
                        proofBitmap = if (frame != null) vm.activePreview else null,
                        onSelect = { lf -> onUpdateEdit { it.withLens(lf) } },
                        onOpenDataSheet = { lf -> onOpenFilterData(lf) },
                    )

                    OpticalPathDiagram(filter = edit.lens)

                    HairlineDivider()

                    // Lab balance
                    OpticalSectionHeader(
                        index = "01",
                        title = "Lab balance",
                        trailing = if (!isRaw) "REQUIRES RAW" else if (edit.oneLight) "ONE-LIGHT" else "BALANCED",
                        trailingAccent = edit.oneLight,
                    )
                    OpticalSegmentedBar(
                        labels = listOf("Balanced", "One-light"),
                        selectedIndex = if (edit.oneLight) 1 else 0,
                        onSelect = { idx ->
                            if (idx == 0) onUpdateEdit { it.copy(oneLight = false, frozen = null) }
                            else if (isRaw) onUpdateEdit { it.copy(oneLight = true, frozen = null) }
                        },
                    )

                    // Camera output selector before capture
                    if (stock.paper && frame == null) {
                        val activePaper = PrintPaper.fromCode(stock.effectivePaper(edit.paper, catalog)) ?: PrintPaper.ENDURA
                        OpticalSectionHeader("02", "Output medium", activePaper.label)
                        OpticalSegmentedBar(
                            labels = PrintPaper.entries.map { it.badge },
                            selectedIndex = PrintPaper.entries.indexOf(activePaper).coerceAtLeast(0),
                            onSelect = { idx -> onUpdateEdit { it.selectOutput(stock, PrintPaper.entries[idx]) } },
                        )
                    }

                    // Film gate (mm)
                    OpticalSectionHeader(if (stock.paper && frame == null) "03" else "02", "Film gate", "${edit.finish.gateMm.toInt()} MM")
                    FilmGateSelector(edit.finish.gateMm) { mm ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(gateMm = mm)) }
                    }

                    FinishCaliperRow("Grain", edit.finish.grain, focused = true) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(grain = v)) }
                    }
                    FinishCaliperRow("Halation", edit.finish.halation, focused = false) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(halation = v)) }
                    }
                    FinishCaliperRow("Diffusion", edit.finish.diffusion, focused = false) { v ->
                        onUpdateEdit { it.copy(finish = it.finish.copy(diffusion = v)) }
                    }

                    if (stock.slide && edit.virtual == null) {
                        val grainShape = RoundedCornerShape(7.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(grainShape)
                                .background(palette.surface)
                                .border(1.dp, palette.line, grainShape)
                                .padding(horizontal = 11.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text("Stock grain · Experimental", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                                Text("Measured reversal grain spectrum", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                            }
                            OpticalMeterSwitch(
                                checked = edit.stockGrain,
                                onCheckedChange = { on -> onUpdateEdit { it.copy(stockGrain = on) } },
                            )
                        }
                    }

                    HairlineDivider()

                    // Opt-in Optical Lab, Output Color Space, Enlarger Optical Dodge & Burn, and B&W controls
                    val hasOpticalLab = edit.chemicalAcutance || edit.lensGlass != null || edit.devProcess != null || edit.sceneLight != null
                    val burn = edit.enlargerBurn ?: EnlargerBurn.OFF
                    val labActive = hasOpticalLab || edit.outputSpace != null || burn.isActive
                    OpticalSectionHeader(
                        index = "04",
                        title = "Optical lab & output",
                        trailing = if (labActive) "OPT-IN ACTIVE" else "OFF BY DEFAULT",
                        trailingAccent = labActive,
                    )

                    // Chemical Acutance (DIR adjacency)
                    val cardShape = RoundedCornerShape(7.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(cardShape)
                            .background(palette.surface)
                            .border(1.dp, palette.line, cardShape)
                            .padding(horizontal = 11.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("Chemical acutance", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                            Text("0.08× developer adjacency edge boost", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                        }
                        OpticalMeterSwitch(
                            checked = edit.chemicalAcutance,
                            onCheckedChange = { on -> onUpdateEdit { it.copy(chemicalAcutance = on) } },
                        )
                    }

                    // Classic MF Glass
                    val glassOptions: List<LensGlassMode?> = listOf(null) + LensGlassMode.entries
                    OpticalSectionHeader("05", "Pre-emulsion lens glass", edit.lensGlass?.title ?: "Off", trailingAccent = edit.lensGlass != null)
                    OpticalSegmentedBar(
                        labels = glassOptions.map { it?.title ?: "Off" },
                        selectedIndex = glassOptions.indexOf(edit.lensGlass).coerceAtLeast(0),
                        onSelect = { idx -> onUpdateEdit { it.copy(lensGlass = glassOptions[idx]) } },
                    )

                    // Zone System Development Process (N / N-1 / +1 / +2)
                    val devOptions: List<DevProcessMode?> = listOf(null) + DevProcessMode.entries
                    OpticalSectionHeader("06", "Zone development", edit.devProcess?.title ?: "Standard (N)", trailingAccent = edit.devProcess != null)
                    OpticalSegmentedBar(
                        labels = devOptions.map { it?.title ?: "N" },
                        selectedIndex = devOptions.indexOf(edit.devProcess).coerceAtLeast(0),
                        onSelect = { idx -> onUpdateEdit { it.copy(devProcess = devOptions[idx]) } },
                    )

                    // Scene Light Spectral Prior
                    if (!stock.isBW) {
                        val lightOptions: List<SceneLightPrior?> = listOf(null) + SceneLightPrior.entries
                        OpticalSectionHeader("07", "Scene light prior", edit.sceneLight?.title ?: "Auto", trailingAccent = edit.sceneLight != null)
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            lightOptions.forEach { prior ->
                                OpticalPill(
                                    text = prior?.title ?: "Auto",
                                    active = edit.sceneLight == prior,
                                    onClick = { onUpdateEdit { it.copy(sceneLight = prior) } },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }

                    // Display / Output Color Space
                    val spaceOptions: List<OutputColorSpace?> = listOf(null) + OutputColorSpace.entries
                    OpticalSectionHeader("08", "Display & export space", edit.outputSpace?.title ?: "sRGB", trailingAccent = edit.outputSpace != null)
                    OpticalSegmentedBar(
                        labels = spaceOptions.map { it?.title ?: "sRGB" },
                        selectedIndex = spaceOptions.indexOf(edit.outputSpace).coerceAtLeast(0),
                        onSelect = { idx -> onUpdateEdit { it.copy(outputSpace = spaceOptions[idx]) } },
                    )

                    // Enlarger-Space Optical Dodge & Burn
                    if (stock.hasPaper) {
                        OpticalSectionHeader(
                            index = "09",
                            title = "Enlarger dodge & burn",
                            trailing = if (burn.isActive) "RESET" else "OFF",
                            trailingAccent = burn.isActive,
                            onTrailingClick = if (burn.isActive) {
                                { onUpdateEdit { it.copy(enlargerBurn = null) } }
                            } else null,
                        )
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(cardShape)
                                .background(palette.surface)
                                .border(1.dp, palette.line, cardShape)
                                .padding(10.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            fun updateBurn(transform: (EnlargerBurn) -> EnlargerBurn) {
                                onUpdateEdit { cur ->
                                    val next = transform(cur.enlargerBurn ?: EnlargerBurn.OFF)
                                    cur.copy(enlargerBurn = if (next.isActive) next else null)
                                }
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text("GRADUATED ND", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                Text(
                                    String.format(Locale.US, "%+.2f EV · %.0f°", burn.gradEv, burn.gradAngle),
                                    fontSize = 10.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (abs(burn.gradEv) > 0.01) palette.signal else palette.ink,
                                    modifier = Modifier.clickable { updateBurn { it.copy(gradEv = 0.0) } },
                                )
                            }
                            OpticalCaliperSlider(
                                value = burn.gradEv.toFloat(),
                                minVal = -2f,
                                maxVal = 2f,
                                defaultVal = 0f,
                                focused = abs(burn.gradEv) > 0.01,
                                step = 0.1f,
                                onChange = { v -> updateBurn { it.copy(gradEv = (v * 10).roundToInt() / 10.0) } },
                            )
                            if (abs(burn.gradEv) > 0.01) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text("HORIZON ANGLE", fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                                    Text(String.format(Locale.US, "%.0f°", burn.gradAngle), fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                }
                                OpticalCaliperSlider(
                                    value = burn.gradAngle.toFloat(),
                                    minVal = -180f,
                                    maxVal = 180f,
                                    defaultVal = 0f,
                                    focused = false,
                                    step = 5f,
                                    onChange = { v -> updateBurn { it.copy(gradAngle = v.roundToInt().toDouble()) } },
                                )
                            }
                            HairlineDivider()
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text("RADIAL BURN / DODGE", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                Text(
                                    String.format(Locale.US, "%+.2f EV", burn.radEv),
                                    fontSize = 10.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = if (abs(burn.radEv) > 0.01) palette.signal else palette.ink,
                                    modifier = Modifier.clickable { updateBurn { it.copy(radEv = 0.0) } },
                                )
                            }
                            OpticalCaliperSlider(
                                value = burn.radEv.toFloat(),
                                minVal = -2f,
                                maxVal = 2f,
                                defaultVal = 0f,
                                focused = abs(burn.radEv) > 0.01,
                                step = 0.1f,
                                onChange = { v -> updateBurn { it.copy(radEv = (v * 10).roundToInt() / 10.0) } },
                            )
                            if (abs(burn.radEv) > 0.01) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text("RADIAL RADIUS", fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = palette.ink3)
                                    Text(String.format(Locale.US, "%.0f%%", burn.radRadius * 100.0), fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                }
                                OpticalCaliperSlider(
                                    value = burn.radRadius.toFloat(),
                                    minVal = 0.08f,
                                    maxVal = 0.90f,
                                    defaultVal = 0.30f,
                                    focused = false,
                                    step = 0.02f,
                                    onChange = { v -> updateBurn { it.copy(radRadius = (v * 50).roundToInt() / 50.0) } },
                                )
                            }
                        }
                    }

                    // B&W Darkroom controls inside Settings (also accessible from Camera before capture!)
                    if (stock.isBW) {
                        val effTone = edit.bwTone ?: BWPaperTone.NEUTRAL_FB
                        HairlineDivider()
                        BWWrattenBayInline(
                            mounted = edit.bwFilter,
                            onSelect = { flt -> onUpdateEdit { it.copy(bwFilter = flt) } },
                        )
                        OpticalSectionHeader("10", "Baryta fiber tone", effTone.title, trailingAccent = effTone != BWPaperTone.NEUTRAL_FB)
                        OpticalSegmentedBar(
                            labels = BWPaperTone.entries.map { it.shortTitle },
                            selectedIndex = BWPaperTone.entries.indexOf(effTone).coerceAtLeast(0),
                            onSelect = { idx ->
                                val next = BWPaperTone.entries[idx]
                                onUpdateEdit { it.copy(bwTone = if (next == BWPaperTone.NEUTRAL_FB) null else next) }
                            },
                        )
                    }
                }
            }
        }
    }
}

@Composable
fun AutoExposureControl(enabled: Boolean, onChange: (Boolean) -> Unit) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(7.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(palette.elev)
            .border(1.dp, palette.line, shape)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text("Auto exposure", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = palette.ink)
            Text(
                if (enabled) "Meter the RAW before film" else "Keep camera exposure baseline",
                fontSize = 10.5.sp,
                color = palette.ink2,
            )
        }
        OpticalMeterSwitch(checked = enabled, onCheckedChange = onChange)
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
    onToggleBradford: ((Boolean) -> Unit)? = null,
    onChangeLensShading: ((Double) -> Unit)? = null,
) {
    val palette = LocalOpticalPalette.current
    var showRawDetails by remember { mutableStateOf(false) }
    val cardShape = RoundedCornerShape(8.dp)
    val modeShort = when {
        edit.autoExposure -> "AUTO"
        edit.rawExposure == RAWExposure.LINEAR -> "LINEAR"
        else -> "CAM EV"
    }
    val baselineText = when {
        edit.autoExposure -> "METERED"
        edit.rawExposure == RAWExposure.LINEAR -> "0.00 EV"
        cameraEV != null -> String.format(Locale.US, "%+.2f EV", cameraEV)
        else -> "DNG TAG"
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(palette.surface)
            .border(1.dp, palette.line, cardShape)
            .padding(11.dp),
        verticalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        OpticalSectionHeader(
            index = "01",
            title = "RAW exposure baseline",
            trailing = modeShort,
            trailingAccent = edit.autoExposure || edit.rawExposure == RAWExposure.LINEAR,
        )

        val telemetry = buildList {
            add(OpticalLedgerEntry("Baseline", baselineText, emphasized = true))
            add(OpticalLedgerEntry("Curve", if (hasToneCurve && !edit.autoExposure && edit.rawExposure == RAWExposure.CAMERA) "DNG TONE" else "LINEAR"))
            if (compensation != null) {
                add(OpticalLedgerEntry("EXIF EV", String.format(Locale.US, "%+.2f", compensation)))
            }
        }
        OpticalLedger(entries = telemetry)

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (edit.autoExposure) 0.5f else 1f),
        ) {
            OpticalSegmentedBar(
                labels = RAWExposure.entries.map { it.title },
                selectedIndex = RAWExposure.entries.indexOf(edit.rawExposure).coerceAtLeast(0),
                onSelect = { idx -> if (!edit.autoExposure) onSelectMode(RAWExposure.entries[idx]) },
            )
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
        Text(caption, fontSize = 11.5.sp, color = palette.ink2, lineHeight = 16.sp)
        if (showDetails) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showRawDetails = !showRawDetails }
                    .padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    "EXIF & METERING DETAILS",
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.85.sp,
                    fontWeight = FontWeight.Medium,
                    color = palette.ink,
                )
                Text(
                    if (showRawDetails) "HIDE" else "SHOW",
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    color = palette.signal,
                )
            }
            if (showRawDetails) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(6.dp))
                        .background(palette.rail)
                        .border(1.dp, palette.line, RoundedCornerShape(6.dp))
                        .padding(horizontal = 9.dp, vertical = 7.dp),
                ) {
                    Text(
                        edit.rawExposure.details(
                            auto = edit.autoExposure,
                            cameraEV = cameraEV,
                            compensation = compensation,
                            toneCurve = hasToneCurve,
                        ),
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        lineHeight = 15.sp,
                        color = palette.ink2,
                    )
                }
            }
        }
        if (onToggleBradford != null || onChangeLensShading != null) {
            HairlineDivider()
            OpticalSectionHeader(
                index = "02",
                title = "RAW color & lens shading",
                trailing = if (edit.rawBradford || edit.lensShading > 1e-4) "ACTIVE" else "OFF",
                trailingAccent = edit.rawBradford || edit.lensShading > 1e-4,
            )
            if (onToggleBradford != null) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                        Text("DNG Bradford color", fontSize = 12.5.sp, color = palette.ink, fontWeight = FontWeight.Medium)
                        Text(
                            "Dual-illuminant DNG matrix interpolation with Bradford adaptation.",
                            fontSize = 10.5.sp, color = palette.ink2, lineHeight = 14.sp,
                        )
                    }
                    OpticalMeterSwitch(checked = edit.rawBradford, onCheckedChange = onToggleBradford)
                }
            }
            if (onChangeLensShading != null) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text("Lens shading", fontSize = 12.5.sp, color = palette.ink, fontWeight = FontWeight.Medium)
                        Text(
                            "${kotlin.math.round(edit.lensShading.coerceIn(0.0, 1.0) * 100).toInt()}%",
                            fontSize = 11.sp, fontFamily = FontFamily.Monospace,
                            color = if (edit.lensShading > 1e-4) palette.signal else palette.ink2,
                        )
                    }
                    androidx.compose.material3.Slider(
                        value = edit.lensShading.coerceIn(0.0, 1.0).toFloat(),
                        onValueChange = { v: Float ->
                            val snapped = kotlin.math.round(v.toDouble().coerceIn(0.0, 1.0) * 20.0) / 20.0
                            onChangeLensShading(if (snapped < 0.01) 0.0 else snapped)
                        },
                        valueRange = 0f..1f,
                    )
                }
            }
        }
    }
}

/**
 * Cohesive Optical Instrument v3 modal for precise numeric axis entry and RAW Camera Exposure
 * baseline calibration (Camera Exposure / Linear RAW / Auto Exposure / EXIF details / Reset).
 */
@Composable
fun PreciseControlDialog(
    title: String,
    help: String?,
    axis: Control,
    currentVal: Double,
    edit: Edit,
    isRawExposure: Boolean,
    cameraEV: Double?,
    hasToneCurve: Boolean,
    exifCompensation: Double?,
    onSelectRawMode: (RAWExposure) -> Unit,
    onToggleAutoExposure: (Boolean) -> Unit,
    onToggleRawBradford: ((Boolean) -> Unit)? = null,
    onChangeLensShading: ((Double) -> Unit)? = null,
    onApplyValue: (Double) -> Unit,
    onReset: () -> Unit,
    onDismiss: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    var text by remember(axis, currentVal) { mutableStateOf(String.format(Locale.US, "%.2f", currentVal)) }
    val parsed = text.trim().replace(',', '.').replace('−', '-').toDoubleOrNull()?.takeIf { it.isFinite() }
    val shape = RoundedCornerShape(12.dp)

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier
                .padding(14.dp)
                .widthIn(max = 440.dp)
                .fillMaxWidth()
                .border(1.dp, palette.lineStrong, shape),
            shape = shape,
            color = palette.rail,
            contentColor = palette.ink,
        ) {
            Column(
                modifier = Modifier
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                OpticalSectionHeader(
                    index = if (isRawExposure) "RAW" else "01",
                    title = if (isRawExposure) "Exposure & RAW baseline" else "Precise entry",
                    trailing = String.format(Locale.US, "−%.1f … +%.1f%s", axis.limit, axis.limit, if (axis.ev) " EV" else ""),
                )
                PanelHeading(title = title, caption = help)

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    IconButton(
                        onClick = {
                            val base = parsed ?: currentVal
                            val next = axis.bounded(base - axis.step * 0.2, currentVal)
                            text = String.format(Locale.US, "%.2f", next)
                        },
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .background(palette.surface)
                            .border(1.dp, palette.line, RoundedCornerShape(7.dp)),
                    ) {
                        Icon(Icons.Default.Remove, "Decrease $title", tint = palette.ink, modifier = Modifier.size(16.dp))
                    }
                    OutlinedTextField(
                        value = text,
                        onValueChange = { text = it },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = {
                            parsed?.let(onApplyValue)
                            onDismiss()
                        }),
                        singleLine = true,
                        colors = opticalTextFieldColors(),
                        suffix = { if (axis.ev) Text("EV", fontFamily = FontFamily.Monospace) },
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(
                        onClick = {
                            val base = parsed ?: currentVal
                            val next = axis.bounded(base + axis.step * 0.2, currentVal)
                            text = String.format(Locale.US, "%.2f", next)
                        },
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .background(palette.surface)
                            .border(1.dp, palette.line, RoundedCornerShape(7.dp)),
                    ) {
                        Icon(Icons.Default.Add, "Increase $title", tint = palette.ink, modifier = Modifier.size(16.dp))
                    }
                }

                if (isRawExposure) {
                    RawExposureControls(
                        edit = edit,
                        cameraEV = cameraEV,
                        hasToneCurve = hasToneCurve,
                        compensation = exifCompensation,
                        showDetails = true,
                        onSelectMode = onSelectRawMode,
                        onToggleAuto = onToggleAutoExposure,
                        onToggleBradford = onToggleRawBradford,
                        onChangeLensShading = onChangeLensShading,
                    )
                }

                HairlineDivider()

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    TextButton(onClick = {
                        onReset()
                        onDismiss()
                    }) {
                        Text(
                            if (isRawExposure) "Reset exposure" else "Reset",
                            fontSize = 11.sp,
                            fontFamily = FontFamily.Monospace,
                            color = palette.signal,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = onDismiss) {
                            Text("Cancel", color = palette.ink2)
                        }
                        Button(
                            onClick = {
                                parsed?.let(onApplyValue)
                                onDismiss()
                            },
                            enabled = parsed != null,
                            colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                            shape = RoundedCornerShape(7.dp),
                            contentPadding = PaddingValues(horizontal = 16.dp),
                            modifier = Modifier.height(36.dp),
                        ) {
                            Text("Apply", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FinishCaliperRow(label: String, value: Double, focused: Boolean, onChange: (Double) -> Unit) {
    val palette = LocalOpticalPalette.current
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(
                label.uppercase(),
                fontSize = 9.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.9.sp,
                color = palette.ink2,
            )
            Text(
                String.format(Locale.US, "%.2f×", value),
                fontSize = 10.5.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                color = if (abs(value - 1.0) > 0.01) palette.signal else palette.ink,
                modifier = Modifier.clickable { onChange(1.0) },
            )
        }
        OpticalCaliperSlider(
            value = value.toFloat(),
            minVal = 0f,
            maxVal = 2f,
            defaultVal = 1f,
            focused = focused,
            step = 0.05f,
            onChange = { onChange((it * 20).roundToInt() / 20.0) },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OpticalPlotSheet(
    title: String, detail: String, stockName: String, onDismiss: () -> Unit,
    content: @Composable () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = palette.rail,
        contentColor = palette.ink,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column {
                OpticalSectionHeader("01", title, detail)
                PanelHeading(title = stockName) {
                    IconButton(onClick = onDismiss, modifier = Modifier.size(48.dp)) {
                        Icon(Icons.Default.Close, "Close $title", tint = palette.ink2, modifier = Modifier.size(18.dp))
                    }
                }
                HairlineDivider()
            }
            content()
        }
    }
}

@Composable
internal fun ExposureCurveSheet(stock: Stock, stockName: String, value: Double, onDismiss: () -> Unit) {
    val exposure = Control.EXPOSURE.label(value, unit = true)
    OpticalPlotSheet("Exposure curve", exposure, stockName, onDismiss) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            OpticalReticle(
                mode = ReticleMode.Sensitometer(
                    value = value,
                    minVal = -Control.EXPOSURE.limit,
                    maxVal = Control.EXPOSURE.limit,
                    isSlide = stock.slide,
                ),
                size = 224.dp,
            )
        }
        Text(
            text = "This curve illustrates how exposure affects film density. The gold dot marks your current setting.",
            fontSize = 13.sp,
            lineHeight = 18.sp,
            color = LocalOpticalPalette.current.ink2,
        )
    }
}

@Composable
internal fun SpectrumSheet(stock: Stock, stockName: String, edit: Edit, onDismiss: () -> Unit) {
    val lens = edit.lens.takeUnless { stock.isBW }
    val wratten = edit.bwFilter.takeIf { stock.isBW }
    OpticalPlotSheet("Spectrum", "380–780 nm", stockName, onDismiss) {
        SpectralSensitivityCard(stock, mountedFilter = lens, mountedBWFilter = wratten)
        val filter = lens?.code ?: wratten?.title
        if (filter != null) {
            Text(
                text = "The dashed line shows $filter transmission.",
                fontSize = 13.sp,
                lineHeight = 18.sp,
                color = LocalOpticalPalette.current.ink2,
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FilterDataSheetModal(
    initialFilter: LensFilter,
    mounted: LensFilter?,
    stock: Stock? = null,
    proofBitmap: Bitmap? = null,
    showBayonet: Boolean = false,
    onMount: (LensFilter?) -> Unit,
    onDismiss: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        contentColor = palette.ink,
        sheetState = rememberModalBottomSheetState(true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 28.dp)
                .verticalScroll(rememberScrollState()),
        ) {
            FilterDataSheetContent(
                initialFilter = initialFilter,
                mounted = mounted,
                stock = stock,
                proofBitmap = proofBitmap,
                showBayonet = showBayonet,
                onMount = onMount,
                onDismiss = onDismiss,
            )
        }
    }
}

private fun wavelengthColor(nm: Float): Color = when {
    nm < 450f -> Color(0xFF7C68FF)
    nm < 500f -> Color(0xFF5EBDFF)
    nm < 565f -> Color(0xFF74E7BF)
    nm < 605f -> Color(0xFFE2A13B)
    else -> Color(0xFFFF8660)
}

private fun wavelengthName(nm: Float): String = when {
    nm < 450f -> "VIOLET"
    nm < 500f -> "BLUE"
    nm < 565f -> "GREEN"
    nm < 605f -> "AMBER"
    else -> "RED"
}

/**
 * Isometric 3-layer silver-halide emulsion stack with clickable plates and live
 * descending monochromatic wavelength optical probe beam.
 */
@Composable
private fun EmulsionStackDiagram(
    activeRecord: String,
    probeNm: Float,
    grayEv: Double,
    onSelectRecord: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = LocalOpticalPalette.current
    val textMeasurer = rememberTextMeasurer()
    val probeCol = wavelengthColor(probeNm)
    val shape = RoundedCornerShape(8.dp)

    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(212.dp)
            .clip(shape)
            .background(palette.well)
            .border(1.dp, if (palette.isLight) palette.lineStrong else Color(0x18FFFFFF), shape)
            .pointerInput(Unit) {
                detectTapGestures { pt ->
                    val fracY = pt.y / size.height.coerceAtLeast(1)
                    when {
                        fracY < 0.36f -> onSelectRecord("b")
                        fracY < 0.56f -> onSelectRecord("g")
                        fracY < 0.78f -> onSelectRecord("r")
                        else -> onSelectRecord("interaction")
                    }
                }
            },
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            val cx = w * 0.36f
            val rx = (w * 0.25f).coerceIn(58.dp.toPx(), 110.dp.toPx())
            val ry = (h * 0.135f).coerceIn(18.dp.toPx(), 32.dp.toPx())
            val baseY = h * 0.80f
            val stepY = h * 0.175f

            data class LayerSpec(
                val rec: String,
                val name: String,
                val sub: String,
                val y: Float,
                val fill: Color,
                val stroke: Color,
            )

            val layers = listOf(
                LayerSpec("interaction", "ORANGE MASK BASE", "ESTAR · INTERLAYER", baseY, Color(0x28F29E4C), Color(0x9EF29E4C)),
                LayerSpec("r", "RED RECORD", "→ CYAN COUPLER", baseY - stepY, Color(0x265EBDFF), Color(0xFF5EBDFF)),
                LayerSpec("g", "GREEN RECORD", "→ MAGENTA COUPLER", baseY - stepY * 2f, Color(0x26E076D2), Color(0xFFE076D2)),
                LayerSpec("b", "BLUE RECORD", "→ YELLOW COUPLER", baseY - stepY * 3f, Color(0x28FFCF7A), Color(0xFFFFCF7A)),
            )

            layers.forEach { layer ->
                val isAct = layer.rec == activeRecord
                val diamond = Path().apply {
                    moveTo(cx, layer.y - ry)
                    lineTo(cx + rx, layer.y)
                    lineTo(cx, layer.y + ry)
                    lineTo(cx - rx, layer.y)
                    close()
                }
                drawPath(diamond, color = if (isAct) layer.fill.copy(alpha = 0.34f) else layer.fill)
                drawPath(
                    diamond,
                    color = if (isAct) Color(0xFFF3F2EE) else layer.stroke,
                    style = Stroke(width = if (isAct) 1.8.dp.toPx() else 1.1.dp.toPx()),
                )

                // Crisp architectural right-side leader callout
                val lx1 = cx + rx + 4.dp.toPx()
                val lx2 = cx + rx + 22.dp.toPx()
                drawLine(
                    color = if (isAct) palette.wellSignal else Color.White.copy(alpha = 0.22f),
                    start = Offset(lx1, layer.y),
                    end = Offset(lx2, layer.y),
                    strokeWidth = if (isAct) 1.4.dp.toPx() else 0.9.dp.toPx(),
                )
                drawCircle(
                    color = if (isAct) palette.wellSignal else layer.stroke,
                    radius = if (isAct) 3.dp.toPx() else 2.2.dp.toPx(),
                    center = Offset(lx1, layer.y),
                )

                val titleLayout = textMeasurer.measure(
                    text = layer.name,
                    style = TextStyle(
                        fontSize = 8.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = if (isAct) FontWeight.SemiBold else FontWeight.Medium,
                        color = if (isAct) Color(0xFFF3F2EE) else Color(0xA6F3F2EE),
                    ),
                )
                val subLayout = textMeasurer.measure(
                    text = layer.sub,
                    style = TextStyle(
                        fontSize = 7.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (isAct) palette.wellSignal else Color(0x66F3F2EE),
                    ),
                )
                drawText(titleLayout, topLeft = Offset(lx2 + 6.dp.toPx(), layer.y - titleLayout.size.height * 0.85f))
                drawText(subLayout, topLeft = Offset(lx2 + 6.dp.toPx(), layer.y + 1.dp.toPx()))
            }

            // Monochromatic incident wavelength probe beam descending into active layer
            val targetY = when (activeRecord) {
                "b" -> baseY - stepY * 3f
                "g" -> baseY - stepY * 2f
                "r" -> baseY - stepY
                else -> baseY
            }
            val beamTop = 22.dp.toPx()
            drawLine(
                brush = Brush.verticalGradient(listOf(probeCol, Color.White.copy(alpha = 0.9f)), startY = beamTop, endY = targetY),
                start = Offset(cx, beamTop),
                end = Offset(cx, targetY),
                strokeWidth = 2.dp.toPx(),
            )
            drawCircle(probeCol, radius = 4.5.dp.toPx(), center = Offset(cx, targetY))
            drawCircle(Color.White, radius = 8.dp.toPx(), center = Offset(cx, targetY), style = Stroke(1.2.dp.toPx()))

            val probeTag = textMeasurer.measure(
                text = "λ = ${probeNm.roundToInt()} NM · ${wavelengthName(probeNm)}",
                style = TextStyle(
                    fontSize = 8.5.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold,
                    color = probeCol,
                ),
            )
            drawText(probeTag, topLeft = Offset(cx - probeTag.size.width * 0.5f, 6.dp.toPx()))
        }

        // Bottom transmission readout overlay
        val transPct = (14.82 * 2.0.pow(-grayEv * 0.45)).coerceIn(0.4, 88.0)
        Text(
            text = String.format(Locale.US, "TRANSMITTED %.1f%%", transPct),
            fontSize = 8.sp,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 0.8.sp,
            color = Color(0x99F3F2EE),
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(horizontal = 10.dp, vertical = 6.dp),
        )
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
    val palette = LocalOpticalPalette.current
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { return }
    val axes = stock.axes ?: return
    val changes = remember(stock.id) {
        mutableStateMapOf<String, Double>().apply {
            edit.virtual?.changes?.forEach { (k, v) -> put(k, v) }
        }
    }
    var record by remember { mutableStateOf("r") } // b, g, r, interaction
    var field by remember { mutableStateOf("contrast") }
    var probeNm by remember { mutableFloatStateOf(640f) }
    val axisKey = if (record == "interaction") "interaction" else "$record.$field"
    val axis = axes[axisKey]
    var variations by remember { mutableStateOf<List<StockLabVariation>>(emptyList()) }
    var curveMode by remember { mutableIntStateOf(2) } // 0=Sens, 1=Dye, 2=H&D
    var showSaveDialog by remember { mutableStateOf(false) }

    LaunchedEffect(axisKey, changes.toMap()) {
        variations = vm.engine.renderStockLabVariations(frame, edit, changes.toMap(), axisKey)
    }

    val activeProfile = variations.firstOrNull { abs(it.value - (changes[axisKey] ?: 0.0)) < 1e-4 }?.profile ?: stock.baseline

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        contentColor = palette.ink,
        sheetState = rememberModalBottomSheetState(true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            PanelHeading(
                "Stock Lab",
                "${stock.name.uppercase()} · VIRTUAL EMULSION BENCH",
                trailing = {
                    if (changes.isNotEmpty()) {
                        TextButton(onClick = { changes.clear() }) {
                            Text("RESET (${changes.size})", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
                        }
                    }
                },
            )

            // 01 / EMULSION BENCH
            OpticalSectionHeader(
                index = "01",
                title = "Emulsion bench",
                trailing = "λ = ${probeNm.roundToInt()} NM · ${wavelengthName(probeNm)}",
                trailingAccent = true,
            )

            // Interactive 3-Layer Silver-Halide Emulsion Stack + Monochromatic Wavelength Probe
            EmulsionStackDiagram(
                activeRecord = record,
                probeNm = probeNm,
                grayEv = edit.offset(Control.EXPOSURE),
                onSelectRecord = { next ->
                    record = next
                    probeNm = when (next) {
                        "b" -> 445f
                        "g" -> 545f
                        "r" -> 640f
                        else -> 585f
                    }
                },
            )

            // Monochromatic Wavelength Probe caliper + spectrum rule
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                OpticalCaliperSlider(
                    value = probeNm,
                    minVal = 380f,
                    maxVal = 780f,
                    defaultVal = 550f,
                    focused = true,
                    step = 5f,
                    onChange = { nm ->
                        probeNm = nm
                        record = when {
                            nm < 495f -> "b"
                            nm < 585f -> "g"
                            else -> "r"
                        }
                    },
                )
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(2.dp)
                        .clip(RoundedCornerShape(1.dp))
                        .background(
                            Brush.horizontalGradient(
                                0.00f to Color(0xFF6C4CFF),
                                0.22f to Color(0xFF3A8DFF),
                                0.46f to Color(0xFF3CD998),
                                0.68f to Color(0xFFF0C94D),
                                0.85f to Color(0xFFF06D42),
                                1.00f to Color(0xFFC92D35),
                            ),
                        ),
                )
            }

            HairlineDivider()

            // 02 / CHARACTERISTIC CURVES (dark/light-aware curve card)
            OpticalSectionHeader(
                index = "02",
                title = "Characteristic curves",
                trailing = "DASHED: BASE · SOLID: DRAFT",
            )
            val curveCardShape = RoundedCornerShape(8.dp)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(curveCardShape)
                    .background(palette.surface)
                    .border(1.dp, palette.line, curveCardShape)
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OpticalSegmentedBar(
                    labels = listOf("Sensitivity", "Dyes", "H&D Curve"),
                    selectedIndex = curveMode,
                    onSelect = { curveMode = it },
                )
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
                        colors = listOf(palette.curveRed, palette.curveGreen, palette.curveBlue),
                        minY = allVals.minOrNull() ?: 0.0,
                        maxY = (allVals.maxOrNull() ?: 1.0).coerceAtLeast((allVals.minOrNull() ?: 0.0) + 0.1),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(126.dp)
                            .clip(RoundedCornerShape(6.dp))
                            .border(1.dp, palette.line, RoundedCornerShape(6.dp)),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        listOf("RED" to palette.curveRed, "GREEN" to palette.curveGreen, "BLUE" to palette.curveBlue).forEach { (lbl, col) ->
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                Box(Modifier.size(width = 10.dp, height = 2.dp).background(col))
                                Text(lbl, fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                            }
                        }
                    }
                }
            }

            HairlineDivider()

            // 03 / LAYER CHEMISTRY
            val curAxisVal = changes[axisKey] ?: 0.0
            OpticalSectionHeader(
                index = "03",
                title = "Layer chemistry",
                trailing = axis?.let { "${it.label.uppercase()} ${String.format(Locale.US, "%+.2f", curAxisVal)}" } ?: record.uppercase(),
                trailingAccent = abs(curAxisVal) > 1e-4,
            )

            // Active emulsion record & parameter pills
            OpticalSegmentedBar(
                labels = listOf("Blue", "Green", "Red", "Interlayer"),
                selectedIndex = listOf("b", "g", "r", "interaction").indexOf(record).coerceAtLeast(0),
                onSelect = { idx ->
                    record = listOf("b", "g", "r", "interaction")[idx]
                    probeNm = listOf(445f, 545f, 640f, 585f)[idx]
                },
            )

            if (record != "interaction") {
                val fields = listOf(
                    "peak" to "Peak", "width" to "Width", "shift" to "Shift",
                    "contrast" to "Contrast", "maximum" to "D-max",
                    "dye" to "Dye λ", "spread" to "Spread", "strength" to "Strength",
                )
                LazyRow(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    items(fields) { (k, lbl) ->
                        OpticalPill(lbl, field == k, { field = k })
                    }
                }
            }

            // 5 live emulsion proof variations
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                variations.forEach { v ->
                    val isSel = abs(v.value - (changes[axisKey] ?: 0.0)) < 1e-4
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clickable {
                                if (abs(v.value) < 1e-6) changes.remove(axisKey) else changes[axisKey] = v.value
                            },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(1f)
                                .clip(RoundedCornerShape(3.dp))
                                .background(palette.well)
                                .proofBorder(isSel),
                        ) {
                            v.bitmap?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                        }
                        Spacer(Modifier.height(3.dp))
                        Text(
                            String.format(Locale.US, "%+.1f", v.value),
                            fontSize = 9.5.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = if (isSel) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (isSel) palette.signal else palette.ink2,
                        )
                    }
                }
            }

            if (axis != null) {
                OpticalCaliperSlider(
                    value = curAxisVal.toFloat(),
                    minVal = axis.lo.toFloat(),
                    maxVal = axis.hi.toFloat(),
                    defaultVal = 0f,
                    focused = true,
                    step = axis.step.toFloat(),
                    onChange = {
                        val snapped = ((it / axis.step).roundToInt() * axis.step).coerceIn(axis.lo, axis.hi)
                        if (abs(snapped) < 1e-6) changes.remove(axisKey) else changes[axisKey] = snapped
                    },
                )
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OpticalPill(
                    text = "Save New Stock…",
                    active = false,
                    enabled = changes.isNotEmpty(),
                    onClick = { showSaveDialog = true },
                    modifier = Modifier.weight(1f).height(42.dp),
                )
                Button(
                    onClick = {
                        if (changes.isEmpty()) onApply(null)
                        else onApply(VirtualStock("${stock.name} Draft", stock.parent, stock.revision, stock.model, catalog.transform, changes.toMap()))
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                    shape = RoundedCornerShape(7.dp),
                    modifier = Modifier.weight(1.1f).height(42.dp),
                ) { Text("Apply Draft ✓", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
    }

    if (showSaveDialog) {
        var name by remember { mutableStateOf("${stock.name} Custom") }
        AlertDialog(
            onDismissRequest = { showSaveDialog = false },
            containerColor = palette.rail,
            title = { Text("Save virtual stock", color = palette.ink) },
            text = {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Name") },
                    singleLine = true,
                    colors = opticalTextFieldColors(),
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        val vs = VirtualStock(name.trim().ifBlank { "${stock.name} Custom" }, stock.parent, stock.revision, stock.model, catalog.transform, changes.toMap())
                        vm.saveVirtualStock(vs)
                        showSaveDialog = false
                        onApply(vs)
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                    shape = RoundedCornerShape(7.dp),
                ) { Text("Save", fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { showSaveDialog = false }) { Text("Cancel", color = palette.ink2) } },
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
    val palette = LocalOpticalPalette.current
    val catalog = vm.catalog ?: return
    val stock = catalog.stocks.getOrElse(edit.index) { return }
    val decision = vm.activeDecision

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        contentColor = palette.ink,
        sheetState = rememberModalBottomSheetState(true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PanelHeading(
                "Lab Tech",
                "${decision.source.uppercase()} · ${decision.status.uppercase()}",
                trailing = {
                    OpticalMeterSwitch(
                        checked = edit.assisted,
                        onCheckedChange = { on -> vm.updateEdit(frame) { it.copy(assisted = on, frozen = null) } },
                    )
                },
            )

            Text(decision.reason, fontSize = 12.5.sp, color = palette.ink2, lineHeight = 18.sp)

            OpticalSectionHeader("01", "Metering intent", edit.intent.title)
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                IntentMode.entries.take(3).forEach { m ->
                    OpticalPill(m.title, edit.intent == m, { vm.updateEdit(frame) { it.copy(intent = m, frozen = null) } }, Modifier.weight(1f))
                }
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                IntentMode.entries.drop(3).forEach { m ->
                    OpticalPill(m.title, edit.intent == m, { vm.updateEdit(frame) { it.copy(intent = m, frozen = null) } }, Modifier.weight(1f))
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OpticalPill(
                    text = "Spot-meter at brackets",
                    active = edit.subject != null,
                    onClick = {
                        val size = 0.16
                        val x = (inspectPoint.x - size / 2).coerceIn(0.0, 1.0 - size)
                        val y = (inspectPoint.y - size / 2).coerceIn(0.0, 1.0 - size)
                        vm.updateEdit(frame) { it.copy(subject = listOf(x, y, size, size), frozen = null) }
                    },
                    modifier = Modifier.weight(1f).height(36.dp),
                )
                if (edit.subject != null) {
                    TextButton(onClick = { vm.updateEdit(frame) { it.copy(subject = null, frozen = null) } }) {
                        Text("CLEAR", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
                    }
                }
            }

            HairlineDivider()

            OpticalSectionHeader("02", "Stop ledger", "MANUAL / LAB / TOTAL")
            Row(modifier = Modifier.fillMaxWidth()) {
                Text("AXIS", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3, modifier = Modifier.weight(1.3f))
                Text("MANUAL", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3, modifier = Modifier.weight(1f))
                Text("LAB", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3, modifier = Modifier.weight(1f))
                Text("TOTAL", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink3, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(34.dp))
            }
            stock.controls.forEach { c ->
                if (c == Control.EXPOSURE) SectionCaption("Develop")
                if (c == Control.PAPER) SectionCaption("Output")
                if (stock.slide && c == Control.WARMTH) SectionCaption("Advanced Film Calibration")
                val pinned = c in edit.pins
                val m = edit.offset(c)
                val d = edit.contribution(c, decision)
                val t = m + d
                val shape = RoundedCornerShape(6.dp)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(palette.surface)
                        .border(1.dp, palette.line, shape)
                        .padding(start = 10.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(stock.controlTitle(c, edit), fontSize = 11.5.sp, color = palette.ink, modifier = Modifier.weight(1.3f))
                    Text(c.label(m), fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = palette.ink2, modifier = Modifier.weight(1f))
                    Text(c.label(d), fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = palette.ink3, modifier = Modifier.weight(1f))
                    Text(c.label(t), fontSize = 11.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, color = palette.ink, modifier = Modifier.weight(1f))
                    IconButton(
                        onClick = {
                            vm.updateEdit(frame) {
                                if (pinned) it.copy(pins = it.pins - c, frozen = null)
                                else it.copy(pins = it.pins + c, manual = it.manual + (c to t), frozen = null)
                            }
                        },
                        modifier = Modifier.size(32.dp),
                    ) {
                        Icon(
                            if (pinned) Icons.Default.Lock else Icons.Default.LockOpen,
                            "Lock",
                            tint = if (pinned) palette.signal else palette.ink3,
                            modifier = Modifier.size(15.dp),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TestStripsSheet(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    val palette = LocalOpticalPalette.current
    var interval by remember { mutableDoubleStateOf(0.5) }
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

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = palette.rail, contentColor = palette.ink) {
        Column(modifier = Modifier.fillMaxWidth().padding(16.dp).padding(bottom = 26.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            PanelHeading("Test strips", "FILM EXPOSURE VARIATIONS")
            OpticalSectionHeader("01", "Bracket interval", "3-STOP PROOF")
            OpticalSegmentedBar(
                labels = listOf("⅓ EV", "½ EV", "1 EV"),
                selectedIndex = when {
                    abs(interval - 1.0 / 3.0) < 0.01 -> 0
                    abs(interval - 0.5) < 0.01 -> 1
                    else -> 2
                },
                onSelect = { idx -> interval = listOf(1.0 / 3.0, 0.5, 1.0)[idx] },
            )
            OpticalSectionHeader("02", "Exposure proofs", "TAP TO APPLY")
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                bitmaps.forEachIndexed { idx, (ev, bmp) ->
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clickable {
                                vm.updateEdit(frame) { it.copy(manual = it.manual + (Control.EXPOSURE to ev)) }
                                onDismiss()
                            },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(0.85f)
                                .clip(RoundedCornerShape(4.dp))
                                .background(palette.well)
                                .proofBorder(idx == 1),
                        ) {
                            bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
                        }
                        Spacer(Modifier.height(5.dp))
                        Text(
                            Control.EXPOSURE.label(ev, true),
                            fontSize = 10.5.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = if (idx == 1) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (idx == 1) palette.signal else palette.ink,
                        )
                    }
                }
            }
        }
    }
}

/**
 * Optical Instrument v3 Crop & Straighten Optical Easel with Horizon Level reticle,
 * straighten caliper (−15° … +15°), aspect gates, orientation controls, and Gate Telemetry.
 */
@Composable
fun CropEditorModal(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    val palette = LocalOpticalPalette.current
    var fullBmp by remember { mutableStateOf<Bitmap?>(null) }
    var rawCrop by remember { mutableStateOf<List<Double>?>(null) }
    var box by remember { mutableStateOf(Framing.fromList(edit.crop)) }
    var geo by remember { mutableStateOf(edit.geometry ?: CropGeometry()) }
    var activePreset by remember { mutableStateOf("Free") }
    var lockedRatio by remember { mutableStateOf<Double?>(null) }
    var gridMode by remember { mutableIntStateOf(0) } // 0 = Thirds, 1 = Golden, 2 = Center
    val aspect = frame.aspect

    LaunchedEffect(frame.id) {
        fullBmp = vm.engine.renderPreview(frame, edit, vm.activeDecision, maxEdge = 1080, applyCrop = false)
        rawCrop = vm.engine.readRawFraming(frame)
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(palette.rail),
        ) {
            // Architectural top bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onDismiss) { Text("Cancel", color = palette.ink2) }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Optical Easel", fontSize = 15.5.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                    Text("CROP & STRAIGHTEN", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, letterSpacing = 1.0.sp, color = palette.ink2)
                }
                Button(
                    onClick = {
                        vm.updateEdit(frame) {
                            it.copy(
                                crop = if (box.isFull()) null else box.toList(),
                                geometry = geo.canonical(),
                            )
                        }
                        onDismiss()
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                    shape = RoundedCornerShape(6.dp),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                    modifier = Modifier.height(34.dp),
                ) { Text("Apply Crop ✓", fontSize = 12.sp, fontWeight = FontWeight.SemiBold) }
            }
            HairlineDivider()

            // Calibrated Darkroom Optical Easel Stage
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .background(palette.well)
                    .padding(14.dp),
                contentAlignment = Alignment.Center,
            ) {
                val bmp = fullBmp
                if (bmp != null) {
                    Box(
                        modifier = Modifier
                            .aspectRatio(aspect.toFloat())
                            .clip(RoundedCornerShape(2.dp))
                            .pointerInput(lockedRatio) {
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
                                                4 -> {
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
                                                5 -> {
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
                                                6 -> {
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
                                                else -> {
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
                        val straightenScale = 1f + (abs(geo.angle).toFloat() * 0.018f)
                        Image(
                            bmp.asImageBitmap(),
                            null,
                            contentScale = ContentScale.FillBounds,
                            modifier = Modifier
                                .fillMaxSize()
                                .graphicsLayer {
                                    rotationZ = geo.rotate.toFloat() + geo.angle.toFloat()
                                    scaleX = (if (geo.flipH) -1f else 1f) * straightenScale
                                    scaleY = (if (geo.flipV) -1f else 1f) * straightenScale
                                },
                        )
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
                            drawPath(mask, Color(0xAD070709))
                            drawRect(Color(0xE0F3F2EE), Offset(rx, ry), Size(rw, rh), style = Stroke(1.2.dp.toPx()))

                            // Composition guides (Thirds / Golden / Center)
                            val guideColor = Color.White.copy(alpha = 0.28f)
                            when (gridMode) {
                                0 -> for (i in 1..2) {
                                    val lx = rx + rw * (i / 3f)
                                    val ly = ry + rh * (i / 3f)
                                    drawLine(guideColor, Offset(lx, ry), Offset(lx, ry + rh), 1f)
                                    drawLine(guideColor, Offset(rx, ly), Offset(rx + rw, ly), 1f)
                                }
                                1 -> listOf(0.382f, 0.618f).forEach { f ->
                                    val lx = rx + rw * f
                                    val ly = ry + rh * f
                                    drawLine(guideColor, Offset(lx, ry), Offset(lx, ry + rh), 1f)
                                    drawLine(guideColor, Offset(rx, ly), Offset(rx + rw, ly), 1f)
                                }
                                else -> {
                                    drawLine(guideColor, Offset(rx + rw * 0.5f, ry), Offset(rx + rw * 0.5f, ry + rh), 1f)
                                    drawLine(guideColor, Offset(rx, ry + rh * 0.5f), Offset(rx + rw, ry + rh * 0.5f), 1f)
                                }
                            }

                            // Architectural L-corner easel handles
                            val arm = 16.dp.toPx()
                            val bs = 2.4.dp.toPx()
                            val hCol = Color.White
                            drawLine(hCol, Offset(rx, ry), Offset(rx + arm, ry), bs)
                            drawLine(hCol, Offset(rx, ry), Offset(rx, ry + arm), bs)
                            drawLine(hCol, Offset(rx + rw, ry), Offset(rx + rw - arm, ry), bs)
                            drawLine(hCol, Offset(rx + rw, ry), Offset(rx + rw, ry + arm), bs)
                            drawLine(hCol, Offset(rx, ry + rh), Offset(rx + arm, ry + rh), bs)
                            drawLine(hCol, Offset(rx, ry + rh), Offset(rx, ry + rh - arm), bs)
                            drawLine(hCol, Offset(rx + rw, ry + rh), Offset(rx + rw - arm, ry + rh), bs)
                            drawLine(hCol, Offset(rx + rw, ry + rh), Offset(rx + rw, ry + rh - arm), bs)
                        }
                    }
                } else {
                    CircularProgressIndicator(color = palette.wellSignal)
                }
            }

            HairlineDivider()

            // Bottom Optical Easel Controls Panel
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 01 / HORIZON STRAIGHTEN + Horizon Level Reticle
                OpticalSectionHeader("01", "Horizon straighten", "−15° … +15°")
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            val sign = if (geo.angle > 0.05) "+" else if (geo.angle < -0.05) "−" else ""
                            Text(
                                text = "$sign${String.format(Locale.US, "%.1f", abs(geo.angle))}",
                                fontSize = 36.sp,
                                fontWeight = FontWeight.Light,
                                letterSpacing = (-1.4).sp,
                                lineHeight = 36.sp,
                                color = palette.ink,
                            )
                            Text(
                                "DEG",
                                fontSize = 10.sp,
                                fontFamily = FontFamily.Monospace,
                                color = palette.ink2,
                                modifier = Modifier.padding(bottom = 4.dp),
                            )
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                            listOf("Thirds", "Golden", "Center").forEachIndexed { idx, lbl ->
                                OpticalPill(lbl, gridMode == idx, { gridMode = idx })
                            }
                        }
                    }
                    OpticalReticle(
                        mode = ReticleMode.HorizonLevel(angleDeg = geo.angle),
                        size = 92.dp,
                    )
                }

                OpticalCaliperSlider(
                    value = geo.angle.toFloat(),
                    minVal = -15f,
                    maxVal = 15f,
                    defaultVal = 0f,
                    focused = true,
                    step = 0.2f,
                    onChange = { a -> geo = geo.copy(angle = (a * 5.0).roundToInt() / 5.0) },
                )

                // 02 / FILM FORMAT GATE presets
                OpticalSectionHeader("02", "Film format gate", "ASPECT LOCK")
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    item {
                        OpticalPill("Free", activePreset == "Free", {
                            activePreset = "Free"; lockedRatio = null; box = Framing.FULL
                        })
                    }
                    if (rawCrop != null) {
                        item {
                            OpticalPill("As shot", activePreset == "As shot", {
                                activePreset = "As shot"
                                box = Framing.fromList(rawCrop)
                                lockedRatio = box.w / box.h
                            })
                        }
                    }
                    items(FilmOptions.cropPresets) { (pw, ph) ->
                        val lbl = "$pw:$ph"
                        OpticalPill(lbl, activePreset == lbl, {
                            activePreset = lbl
                            val normRatio = (pw.toDouble() / ph.toDouble()) / aspect
                            lockedRatio = normRatio
                            box = Framing.fitted(normRatio)
                        })
                    }
                }

                // 03 / ORIENTATION + GATE TELEMETRY
                val px = Framing.pixels(if (box.isFull()) null else box.toList(), frame.width, frame.height)
                val isSquare = abs(box.w * aspect - box.h) < 0.001
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    OpticalPill("↺ 90°", false, { geo = geo.copy(rotate = (geo.rotate + 270) % 360) }, Modifier.weight(1f))
                    OpticalPill("↻ 90°", false, { geo = geo.copy(rotate = (geo.rotate + 90) % 360) }, Modifier.weight(1f))
                    OpticalPill("Flip H", geo.flipH, { geo = geo.copy(flipH = !geo.flipH) }, Modifier.weight(1f))
                    OpticalPill("Flip V", geo.flipV, { geo = geo.copy(flipV = !geo.flipV) }, Modifier.weight(1f))
                    OpticalPill(
                        text = "Swap",
                        active = false,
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
                        modifier = Modifier.weight(1f),
                    )
                }

                OpticalLedger(
                    entries = listOf(
                        OpticalLedgerEntry("Original", "${frame.width}×${frame.height}"),
                        OpticalLedgerEntry("Cropped", "${px.w}×${px.h}", emphasized = true),
                        OpticalLedgerEntry("Ratio", activePreset),
                    ),
                )

                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = {
                        box = Framing.FULL
                        geo = CropGeometry()
                        activePreset = "Free"
                        lockedRatio = null
                    }) {
                        Text("RESET EASEL", fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExportSheet(vm: AppViewModel, frame: Frame, edit: Edit, onDismiss: () -> Unit) {
    val palette = LocalOpticalPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var format by remember { mutableStateOf(ExportFormat.HEIC) }
    var outputEdge by remember { mutableStateOf(0) }
    var quality by remember { mutableStateOf(96) }
    var preserveMetadata by remember { mutableStateOf(true) }
    var sidecar by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    val cropPx = Framing.pixels(edit.crop, frame.width, frame.height)
    val longEdge = max(cropPx.w, cropPx.h)
    val outW = if (outputEdge > 0 && longEdge > outputEdge) max(1, kotlin.math.round(cropPx.w * outputEdge.toDouble() / longEdge).toInt()) else cropPx.w
    val outH = if (outputEdge > 0 && longEdge > outputEdge) max(1, kotlin.math.round(cropPx.h * outputEdge.toDouble() / longEdge).toInt()) else cropPx.h

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        contentColor = palette.ink,
        sheetState = rememberModalBottomSheetState(true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PanelHeading("Export Print Order", "OPTICAL ARCHIVAL RENDER")

            OpticalLedger(
                entries = listOf(
                    OpticalLedgerEntry("Output", "${outW}×${outH}", emphasized = true),
                    OpticalLedgerEntry("Format", format.label),
                    OpticalLedgerEntry(
                        "Depth",
                        if (format == ExportFormat.JPEG || format == ExportFormat.HEIC) "$quality%" else "16-BIT",
                    ),
                    OpticalLedgerEntry("Recipe", if (sidecar) ".JSON" else "NONE", valueColor = if (sidecar) palette.signal else palette.ink3),
                ),
            )

            OpticalSectionHeader("01", "File format", "ARCHIVAL RENDER")
            ExportFormat.entries.forEach { fmt ->
                val active = format == fmt
                val shape = RoundedCornerShape(8.dp)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(if (active) palette.elev else palette.surface)
                        .border(if (active) 1.3.dp else 1.dp, if (active) palette.invBg else palette.line, shape)
                        .clickable { format = fmt }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(
                            modifier = Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(if (active) palette.signal else palette.lineStrong),
                        )
                        Text(fmt.label, fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium, color = palette.ink)
                    }
                    Text(
                        fmt.detail,
                        fontSize = 10.sp,
                        fontFamily = FontFamily.Monospace,
                        color = if (active) palette.signal else palette.ink2,
                    )
                }
            }

            OpticalSectionHeader("02", "Long edge", if (outputEdge == 0) "NATIVE" else "${outputEdge} PX")
            val edgeOptions = listOf(0 to "Orig", 4096 to "4096", 3000 to "3000", 2048 to "2048", 1600 to "1600", 1080 to "1080")
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                edgeOptions.forEach { (edgeVal, label) ->
                    OpticalPill(label, outputEdge == edgeVal, { outputEdge = edgeVal }, Modifier.weight(1f))
                }
            }

            if (format == ExportFormat.JPEG || format == ExportFormat.HEIC) {
                OpticalSectionHeader("03", "${format.label} quality", "$quality%", trailingAccent = quality != 96)
                OpticalCaliperSlider(
                    value = quality.toFloat(),
                    minVal = 60f,
                    maxVal = 100f,
                    defaultVal = 96f,
                    focused = true,
                    step = 1f,
                    onChange = { quality = it.roundToInt().coerceIn(60, 100) },
                )
            }

            OpticalSectionHeader(
                if (format == ExportFormat.JPEG || format == ExportFormat.HEIC) "04" else "03",
                "Destination & metadata",
                vm.exportDestination.shortLabel,
            )
            OpticalSegmentedBar(
                labels = ExportSaveDestination.entries.map { it.shortLabel },
                selectedIndex = ExportSaveDestination.entries.indexOf(vm.exportDestination).coerceAtLeast(0),
                onSelect = { idx -> vm.setExportDest(ExportSaveDestination.entries[idx]) },
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(6.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(6.dp))
                    .padding(horizontal = 10.dp, vertical = 7.dp),
            ) {
                Text(vm.exportDestination.relativePath, fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
            }

            val toggleShape = RoundedCornerShape(8.dp)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(toggleShape)
                    .background(palette.surface)
                    .border(1.dp, palette.line, toggleShape)
                    .padding(horizontal = 12.dp, vertical = 6.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("Preserve EXIF metadata", color = palette.ink, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Camera, lens, GPS & capture timestamp", fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                    }
                    OpticalMeterSwitch(checked = preserveMetadata, onCheckedChange = { preserveMetadata = it })
                }
                HairlineDivider()
                Row(
                    modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("Include .film.json recipe", color = palette.ink, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        Text("Archival replay sidecar for Mac & iPad", fontSize = 9.5.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                    }
                    OpticalMeterSwitch(checked = sidecar, onCheckedChange = { sidecar = it })
                }
            }

            if (vm.catalog?.let { frame.isRaw(it) } == true) {
                val isCamShot = frame.name.startsWith("FC_") && frame.extension.equals("dng", ignoreCase = true)
                val origDest = if (isCamShot) FilmStoragePaths.CAMERA_RAW else FilmStoragePaths.ROLL
                val origLabel = if (isCamShot) "Camera/RAW" else "Roll"
                OpticalPill(
                    text = "Save original uncropped RAW to $origLabel",
                    active = false,
                    onClick = {
                        vm.exportOriginalDng(frame, origDest)
                        onDismiss()
                    },
                    modifier = Modifier.fillMaxWidth().height(38.dp),
                )
            }

            if (busy) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(color = palette.signal, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(10.dp))
                    Text("Developing full resolution…", color = palette.ink2, fontSize = 13.sp)
                }
            } else {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OpticalPill(
                        text = "Share",
                        active = false,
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
                        modifier = Modifier.weight(1f).height(42.dp),
                    )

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
                        colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                        shape = RoundedCornerShape(7.dp),
                        modifier = Modifier.weight(1.3f).height(42.dp),
                    ) { Text("Save Print ↗", fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                }
            }
        }
    }
}
