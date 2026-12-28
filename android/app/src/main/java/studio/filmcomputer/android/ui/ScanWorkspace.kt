package studio.filmcomputer.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.*
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.core.*

@Composable
internal fun ScanWorkspace(
    vm: AppViewModel, frame: Frame, stock: Stock, entry: Edit, point: Offset,
    compareOutputs: Boolean,
    close: (Edit?, Offset) -> Unit,
) {
    val state = remember(frame.id) { ScanState(entry, stock, compareOutputs).apply {
        this.point = point
        previewBitmap = vm.activePreview
    } }
    fun cancel() {
        if (state.dirty) state.panel = ScanPanel.DISCARD else close(null, point)
    }
    fun applyDraft() = close(state.result(), state.point)
    DisposableEffect(state) { onDispose { vm.onScanClosed() } }
    BackHandler { cancel() }
    ScanWorkspaceContent(vm.engine, frame, state, ::cancel, ::applyDraft)
    when (state.panel) {
        ScanPanel.PROOFS, ScanPanel.PRESETS -> SavedScans(vm, frame, state)
        ScanPanel.DISCARD -> AlertDialog(
            onDismissRequest = { state.panel = null },
            title = { Text("Discard Finish changes?") },
            text = { Text("This will discard your draft on every output. Saved proofs will stay available.") },
            confirmButton = { TextButton(onClick = { close(null, point) }) { Text("Discard") } },
            dismissButton = { TextButton(onClick = { state.panel = null }) { Text("Keep editing") } },
        )
        else -> Unit
    }
}

@Composable
internal fun ScanWorkspaceContent(
    engine: DarkroomEngine, frame: Frame, state: ScanState, cancel: () -> Unit, apply: () -> Unit,
) {
    ScanRendering(engine, frame, state)
    BoxWithConstraints(Modifier.fillMaxSize().background(FcColors.Stage).safeDrawingPadding()) {
        val availableWidth = maxWidth
        val side = maxWidth > maxHeight && maxWidth >= 500.dp
        val shallow = maxHeight < 470.dp
        val toolsWidth = (maxWidth * .34f).coerceIn(264.dp, 408.dp)
        val deckHeight = (maxHeight * .35f).coerceIn(174.dp, 410.dp).coerceAtMost(maxHeight * .42f)
        Column(Modifier.fillMaxSize()) {
            ScanHeader(state, state.entry.stockName(engine.catalog), availableWidth, cancel, apply)
            HairlineDivider()
            if (side) {
                Row(Modifier.weight(1f)) {
                    ScanStage(engine, frame, state, shallow, Modifier.weight(1f).fillMaxHeight())
                    if (!state.collapsed) {
                        VerticalDivider(color = FcColors.Rule)
                        ScanInspector(state, Modifier.fillMaxHeight().width(toolsWidth))
                    }
                }
            } else {
                ScanStage(engine, frame, state, shallow, Modifier.weight(1f).fillMaxWidth())
                if (!state.collapsed) {
                    HairlineDivider()
                    ScanInspector(state, Modifier.fillMaxWidth().height(deckHeight))
                }
            }
        }
        state.notice?.let { message ->
            LaunchedEffect(message) { delay(3400); state.notice = null }
            Text(message, Modifier.align(Alignment.BottomCenter).padding(12.dp)
                .background(FcColors.PanelElevated, RoundedCornerShape(10.dp))
                .clickable { state.notice = null }.padding(14.dp), fontSize = 14.sp, color = Color.White)
        }
    }
    if (state.panel == ScanPanel.GUIDE) ScanGuide { state.panel = null }
    if (state.panel == ScanPanel.BALANCE) BalancePicker(engine, frame, state)
    state.numeric?.let { ScanNumber(it, state) }
}

@Composable
private fun ScanHeader(s: ScanState, film: String, width: Dp, cancel: () -> Unit, apply: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    var output by remember { mutableStateOf(false) }
    val roomy = width >= 750.dp
    val showGuide = width >= 390.dp
    Row(Modifier.fillMaxWidth().height(if (roomy) 52.dp else 48.dp).padding(horizontal = 5.dp),
        verticalAlignment = Alignment.CenterVertically) {
        ScanTextButton("Cancel", action = cancel)
        Box(Modifier.weight(1f)) {
            Column(Modifier.fillMaxWidth().clickable(enabled = s.stock.paper) { output = true }
                .padding(horizontal = 4.dp).testTag("scan-output-menu")) {
                Text(if (width >= 420.dp) "Finish  ·  " + film else "Finish", fontSize = 15.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
                Text(s.outputTitle + if (s.stock.paper) " ▾" else "", maxLines = 1, overflow = TextOverflow.Ellipsis,
                    fontSize = 11.sp, color = if (s.dirty) FcColors.Marker else FcColors.Silver)
            }
            DropdownMenu(expanded = output, onDismissRequest = { output = false }) {
                PrintPaper.entries.forEach { paper ->
                    DropdownMenuItem(text = { Text(paper.label, color = if (s.outputId == paper.code) FcColors.Marker else FcColors.Ink) },
                        onClick = { output = false; s.choose(paper) })
                }
            }
        }
        if (showGuide) ScanTextButton("Guide") { s.panel = ScanPanel.GUIDE }
        if (roomy) {
            ScanTextButton("Presets") { s.panel = ScanPanel.PRESETS }
            ScanTextButton("Proofs", s.pinned != null) { s.panel = ScanPanel.PROOFS }
        }
        IconButton(onClick = s::undo, enabled = s.canUndo, modifier = Modifier.size(38.dp)) {
            Icon(Icons.AutoMirrored.Filled.Undo, "Undo Finish change", Modifier.size(18.dp))
        }
        IconButton(onClick = s::redo, enabled = s.canRedo, modifier = Modifier.size(38.dp)) {
            Icon(Icons.AutoMirrored.Filled.Redo, "Redo Finish change", Modifier.size(18.dp))
        }
        Box {
            IconButton(onClick = { menu = true }, modifier = Modifier.size(40.dp)) {
                Icon(Icons.Default.MoreHoriz, "Finish tools", tint = if (s.clipping || s.bypass) FcColors.Marker else FcColors.Ink)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                @Composable fun option(title: String, action: () -> Unit) {
                    DropdownMenuItem(text = { Text(title) }, onClick = { menu = false; action() })
                }
                if (!roomy) {
                    if (!showGuide) option("Guide") { s.panel = ScanPanel.GUIDE }
                    option("Presets") { s.panel = ScanPanel.PRESETS }
                    option("Proofs") { s.panel = ScanPanel.PROOFS }
                    HairlineDivider()
                }
                option(if (s.clipping) "Hide clipping" else "Show clipping") {
                    s.actualPixels = false
                    s.ensureCanvas()
                    s.clipping = !s.clipping
                }
                option(if (s.bypass) "Enable Finish" else "Bypass Finish") {
                    s.actualPixels = false
                    s.bypass = !s.bypass
                }
                option(if (s.collapsed) "Show controls" else "Hide controls") { s.collapsed = !s.collapsed }
                option("Reset this output") { s.reset() }
            }
        }
        Button(onClick = apply, enabled = s.decision != null, contentPadding = PaddingValues(horizontal = 13.dp),
            shape = RoundedCornerShape(9.dp), modifier = Modifier.height(36.dp).testTag("scan-apply")) {
            Text("Apply", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
internal fun ScanTextButton(title: String, selected: Boolean = false, modifier: Modifier = Modifier, action: () -> Unit) {
    Box(modifier.semantics { this.selected = selected }.clickable(role = Role.Button, onClick = action)
        .padding(horizontal = 7.dp).heightIn(min = 36.dp), contentAlignment = Alignment.Center) {
        Text(title, color = if (selected) FcColors.Marker else FcColors.Silver, maxLines = 1,
            fontSize = 13.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium)
    }
}

// Keep tentative renders and analysis inside the workspace. Cancellation of a
// superseded request must never overwrite a newer preview or the Develop image.
internal suspend fun <T> ScanState.render(block: suspend () -> T?): T? {
    return try { block() } catch (cancel: CancellationException) { throw cancel }
    catch (failure: Exception) { message(failure.message ?: "Could not render Finish preview"); null }
}

@Composable
private fun ScanRendering(engine: DarkroomEngine, frame: Frame, state: ScanState) {
    LaunchedEffect(frame) {
        state.decision = state.render { engine.resolveDecision(frame, state.entry) }
        if (state.decision == null) state.message("Unable to resolve the film settings. Reopen Finish to retry.")
    }
    LaunchedEffect(state.sampling, state.maskZone, state.loupe, state.actualPixels) {
        if (state.sampling || state.maskZone >= 0 || state.loupe || state.actualPixels) state.ensureCanvas()
    }
    val decision = state.draft.frozen ?: state.decision ?: return
    val sample = state.pendingSample
    val request = state.suggesting
    LaunchedEffect(sample, request, state.draft) {
        if (sample == null && !request) return@LaunchedEffect
        val base = state.committed
        fun choice(name: String, warmth: Double, tint: Double) =
            BalanceChoice(name, base.with(ScanControl.WARMTH, warmth).with(ScanControl.TINT, tint))
        val choices = mutableListOf(BalanceChoice("Current", base))
        if (sample != null) {
            val pick = state.render { engine.sampleScanNeutral(frame, state.draft, decision, sample.x, sample.y) }
            if (pick != null && pick.ok) {
                choices.add(choice("Half", pick.halfWarmth, pick.halfTint))
                choices.add(choice("Full", pick.fullWarmth, pick.fullTint))
            } else state.message(pick?.reason ?: "Unable to sample this area")
        } else {
            val pick = state.render { engine.suggestScanBalance(frame, state.draft, decision) }
            if (pick != null && !pick.withheld) {
                choices.add(choice("Neutral", pick.neutralWarmth, pick.neutralTint))
                choices.add(choice("Warmer", pick.warmerWarmth, pick.baseTint))
                choices.add(choice("Cooler", pick.coolerWarmth, pick.baseTint))
            } else state.message(pick?.reason ?: "Unable to suggest a correction")
        }
        state.suggesting = false
        state.pendingSample = null
        if (choices.size > 1) {
            state.balance = choices
            state.panel = ScanPanel.BALANCE
        }
    }
    val edit = state.live()
    val mask = if (state.clipping || state.bypass) -1 else state.maskZone
    val clipping = state.clipping
    val adjusting = state.adjusting
    val inspect = state.tab == ScanTab.INSPECT
    LaunchedEffect(edit, decision, mask, clipping, adjusting, inspect) {
        if (adjusting) delay(28)
        val result = state.render {
            engine.renderScanPreview(frame, edit, decision, if (adjusting) 640 else 1200, clipping, mask, inspect)
        }
        if (result != null) {
            state.previewBitmap = result.bitmap
            state.clippingStats = result.clipping
            state.scopes = result.scopes
        } else if (!adjusting) state.message("Could not render this output")
    }
}
