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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.core.*

@Composable
internal fun ScanWorkspace(
    vm: AppViewModel, frame: Frame, stock: Stock, entry: Edit, point: Offset,
    compareOutputs: Boolean,
    close: (Edit?, Offset) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val state = remember(frame.id) {
        ScanState(entry, stock, compareOutputs).apply {
            this.point = point
            previewBitmap = vm.activePreview
        }
    }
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
            containerColor = palette.rail,
            title = { Text("Discard Finish changes?", color = palette.ink) },
            text = { Text("This will discard your draft on every output. Saved proofs will stay available.", color = palette.ink2) },
            confirmButton = { TextButton(onClick = { close(null, point) }) { Text("Discard", color = palette.danger) } },
            dismissButton = { TextButton(onClick = { state.panel = null }) { Text("Keep editing", color = palette.ink) } },
        )
        else -> Unit
    }
}

@Composable
internal fun ScanWorkspaceContent(
    engine: DarkroomEngine, frame: Frame, state: ScanState, cancel: () -> Unit, apply: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    ScanRendering(engine, frame, state)
    BoxWithConstraints(Modifier.fillMaxSize().background(palette.bg).safeDrawingPadding()) {
        val availableWidth = maxWidth
        val side = maxWidth > maxHeight && maxWidth >= 500.dp
        val shallow = maxHeight < 470.dp
        val toolsWidth = (maxWidth * .36f).coerceIn(278.dp, 418.dp)
        val deckHeight = (maxHeight * .38f).coerceIn(184.dp, 420.dp).coerceAtMost(maxHeight * .44f)
        Column(Modifier.fillMaxSize()) {
            ScanHeader(state, state.entry.stockName(engine.catalog), availableWidth, cancel, apply)
            HairlineDivider()
            if (side) {
                Row(Modifier.weight(1f)) {
                    ScanStage(engine, frame, state, shallow, Modifier.weight(1f).fillMaxHeight())
                    if (!state.collapsed) {
                        VerticalDivider(color = palette.line)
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
            Text(
                message,
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(12.dp)
                    .background(palette.glass, RoundedCornerShape(10.dp))
                    .border(1.dp, palette.glassLine, RoundedCornerShape(10.dp))
                    .clickable { state.notice = null }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                fontSize = 12.5.sp,
                color = Color(0xFFF3F2EE),
            )
        }
    }
    if (state.panel == ScanPanel.GUIDE) ScanGuide { state.panel = null }
    if (state.panel == ScanPanel.BALANCE) BalancePicker(engine, frame, state)
    state.numeric?.let { ScanNumber(it, state) }
}

@Composable
private fun ScanHeader(s: ScanState, film: String, width: Dp, cancel: () -> Unit, apply: () -> Unit) {
    val palette = LocalOpticalPalette.current
    val toggleMode = LocalOpticalModeToggle.current
    var menu by remember { mutableStateOf(false) }
    var showOutputSheet by remember { mutableStateOf(false) }
    val roomy = width >= 750.dp
    val showGuide = width >= 390.dp
    val showModeToggle = width >= 430.dp
    Row(
        Modifier
            .fillMaxWidth()
            .height(if (roomy) 54.dp else 48.dp)
            .background(palette.rail)
            .padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ScanTextButton("Cancel", action = cancel)
        Box(Modifier.weight(1f)) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .clickable(enabled = s.stock.paper || s.stock.slide) { showOutputSheet = true }
                    .padding(horizontal = 4.dp)
                    .testTag("scan-output-menu"),
            ) {
                Text(
                    if (width >= 420.dp) "Finish  ·  $film" else "Finish",
                    fontSize = 14.5.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    fontWeight = FontWeight.Medium,
                    color = palette.ink,
                )
                Text(
                    (s.outputTitle + if (s.stock.paper || s.stock.slide) " ▾" else "").uppercase(),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    fontSize = 9.5.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.7.sp,
                    color = if (s.dirty) palette.signal else palette.ink2,
                )
            }
        }
        if (showGuide) ScanTextButton("Guide") { s.panel = ScanPanel.GUIDE }
        if (roomy) {
            ScanTextButton("Presets") { s.panel = ScanPanel.PRESETS }
            ScanTextButton("Proofs", s.pinned != null) { s.panel = ScanPanel.PROOFS }
        }
        if (showModeToggle) {
            OpticalModeToggleButton(compact = true)
        }
        IconButton(onClick = s::undo, enabled = s.canUndo, modifier = Modifier.size(36.dp)) {
            Icon(
                Icons.AutoMirrored.Filled.Undo,
                "Undo Finish change",
                tint = if (s.canUndo) palette.ink2 else palette.ink3.copy(alpha = 0.30f),
                modifier = Modifier.size(17.dp),
            )
        }
        IconButton(onClick = s::redo, enabled = s.canRedo, modifier = Modifier.size(36.dp)) {
            Icon(
                Icons.AutoMirrored.Filled.Redo,
                "Redo Finish change",
                tint = if (s.canRedo) palette.ink2 else palette.ink3.copy(alpha = 0.30f),
                modifier = Modifier.size(17.dp),
            )
        }
        Box {
            IconButton(onClick = { menu = true }, modifier = Modifier.size(36.dp)) {
                Icon(Icons.Default.MoreHoriz, "Finish tools", tint = if (s.clipping || s.bypass) palette.signal else palette.ink2)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = palette.rail) {
                @Composable fun option(title: String, action: () -> Unit) {
                    DropdownMenuItem(text = { Text(title, color = palette.ink) }, onClick = { menu = false; action() })
                }
                if (!roomy) {
                    if (!showGuide) option("Guide") { s.panel = ScanPanel.GUIDE }
                    option("Presets") { s.panel = ScanPanel.PRESETS }
                    option("Proofs") { s.panel = ScanPanel.PROOFS }
                    if (!showModeToggle) {
                        option(if (palette.isLight) "Switch to Darkroom" else "Switch to Light Table (D50)") { toggleMode() }
                    }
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
        Button(
            onClick = apply,
            enabled = s.decision != null,
            colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
            contentPadding = PaddingValues(horizontal = 12.dp),
            shape = RoundedCornerShape(7.dp),
            modifier = Modifier.height(34.dp).testTag("scan-apply"),
        ) {
            Text(
                if (width >= 520.dp) "Apply Finish ✓" else "Apply ✓",
                fontSize = 12.5.sp,
                fontWeight = FontWeight.SemiBold,
            )
        }
    }
    if (showOutputSheet) {
        OutputPickerSheet(
            stock = s.stock,
            edit = s.draft,
            stockName = film,
            onSelectPaper = { paper -> s.choose(paper) },
            onSelectSlideView = { mode ->
                if (mode == "lightbox") s.select(ScanMode.LIGHTBOX) else s.select(ScanMode.ADJUSTED)
            },
            onCompare = if (s.stock.paper) {
                { s.select(ScanMode.OUTPUTS) }
            } else null,
            onDismiss = { showOutputSheet = false },
        )
    }
}

@Composable
internal fun ScanTextButton(title: String, selected: Boolean = false, modifier: Modifier = Modifier, action: () -> Unit) {
    val palette = LocalOpticalPalette.current
    Box(
        modifier
            .semantics { this.selected = selected }
            .clickable(role = Role.Button, onClick = action)
            .padding(horizontal = 7.dp)
            .heightIn(min = 36.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            title,
            color = if (selected) palette.ink else palette.ink2,
            maxLines = 1,
            fontSize = 12.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
        )
    }
}

// Keep tentative renders and analysis inside the workspace. Cancellation of a
// superseded request must never overwrite a newer preview or the Develop image.
internal suspend fun <T> ScanState.render(block: suspend () -> T?): T? {
    return try { block() } catch (cancel: CancellationException) { throw cancel }
    catch (failure: Exception) { message(failure.message ?: "Could not render Finish preview"); null }
}

private data class ScanRenderRequest(
    val edit: Edit,
    val decision: Decision,
    val mask: Int,
    val clipping: Boolean,
    val adjusting: Boolean,
    val inspect: Boolean,
)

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
    val inspect = state.tab == ScanTab.INSPECT || state.tab == ScanTab.TONE
    val renderReq = ScanRenderRequest(edit, decision, mask, clipping, adjusting, inspect)
    val channel = remember(frame.id) { Channel<ScanRenderRequest>(Channel.CONFLATED) }
    LaunchedEffect(renderReq) {
        channel.trySend(renderReq)
    }
    // Conflated consumer loop: never starves on 60–120 Hz touchscreens, keeps at most
    // one Finish render in flight while skipping heavy waveform/vectorscope work mid-drag,
    // and immediately settles at 1200 px + full scopes on release.
    LaunchedEffect(frame.id) {
        for (req in channel) {
            val includeScopes = req.inspect && !req.adjusting
            val result = state.render {
                engine.renderScanPreview(
                    frame, req.edit, req.decision,
                    maxEdge = if (req.adjusting) 640 else 1200,
                    clipping = req.clipping,
                    maskZone = req.mask,
                    includeScopes = includeScopes,
                )
            }
            if (result != null) {
                state.previewBitmap = result.bitmap
                state.clippingStats = result.clipping
                if (result.scopes != null || !req.inspect) {
                    state.scopes = result.scopes
                }
            } else if (!req.adjusting) {
                state.message("Could not render this output")
            }
        }
    }
}
