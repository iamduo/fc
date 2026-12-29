package studio.filmcomputer.android.ui

import android.graphics.Bitmap
import androidx.compose.runtime.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import studio.filmcomputer.android.core.*

enum class ScanTab { TONE, COLOR, DETAIL, INSPECT }

internal enum class ScanMode(val title: String) {
    ADJUSTED("Adjusted"), ORIGINAL("Original"), WIPE("Wipe"), OUTPUTS("4 Outputs"),
    LIGHTBOX("Lightbox"), PINNED("Pinned")
}

internal enum class PinnedLayout(val title: String) {
    SIDE("Side by side"), STACKED("Stacked"), WIPE("Wipe")
}

internal enum class ScanPanel { GUIDE, PROOFS, PRESETS, DISCARD, BALANCE }

internal data class BalanceChoice(val title: String, val finish: ScanFinish)

/** A Scan session never writes through to Develop until Apply. Keep inactive
 * sharpening and zone settings editable even when the finish still has no effect. */
class ScanState(val entry: Edit, val stock: Stock, compareOutputs: Boolean = false) {
    internal val inspectorTools = mutableMapOf<String, ScanInspectorTools>()
    private val start = if (stock.slide) entry.copy(slideView = "lab_scan") else entry
    private val past = mutableStateListOf<Edit>()
    private val future = mutableStateListOf<Edit>()
    internal var draft by mutableStateOf(start)
        private set
    private var audition by mutableStateOf<ScanFinish?>(null)
    val committed get() = draft.activeScan(stock)
    val finish get() = audition ?: committed
    val outputId get() = draft.scanOutputId(stock)
    val outputTitle get() = PrintPaper.fromCode(outputId)?.label ?: "Lab Scan"
    val adjusting get() = audition != null
    val canUndo get() = past.isNotEmpty()
    val canRedo get() = future.isNotEmpty()
    val dirty get() = draft != start

    var active by mutableStateOf(ScanControl.EXPOSURE)
    private val last = mutableMapOf(
        ScanTab.TONE to ScanControl.EXPOSURE,
        ScanTab.COLOR to ScanControl.WARMTH,
        ScanTab.DETAIL to ScanControl.SHARPEN_AMOUNT,
    )
    private var selectedTab by mutableStateOf(ScanTab.TONE)
    var tab: ScanTab
        get() = selectedTab
        set(next) {
            if (next == selectedTab) return
            if (selectedTab != ScanTab.INSPECT) last[selectedTab] = active
            selectedTab = next
            last[next]?.let { active = it }
            cancelPreview()
            sampling = false
            maskZone = -1
            collapsed = false
        }
    // Output compares what each medium currently delivers. Finish starts with the
    // active draft, then compares that same draft across media on request.
    private val openingGrid = compareOutputs && stock.paper
    internal var mode by mutableStateOf(if (openingGrid) ScanMode.OUTPUTS else ScanMode.ADJUSTED)
        private set
    internal var panel by mutableStateOf<ScanPanel?>(null)
    var numeric by mutableStateOf<ScanControl?>(null)
    var previewBitmap by mutableStateOf<Bitmap?>(null)
    var scopes by mutableStateOf<ScanScopes?>(null)
    var clippingStats by mutableStateOf(FloatArray(10))
    var clipping by mutableStateOf(false)
    var bypass by mutableStateOf(false)
    var surround by mutableStateOf(DarkroomPalette.well)
    var loupe by mutableStateOf(false)
    var maskZone by mutableIntStateOf(-1)
    internal var transform by mutableStateOf(StageTransform())
    var actualPixels by mutableStateOf(false)
    var sampling by mutableStateOf(false)
    var collapsed by mutableStateOf(false)
    var point by mutableStateOf(Offset(.5f, .5f))
    var second by mutableStateOf<Offset?>(null)
    var placingSecond by mutableStateOf(false)
    var split by mutableFloatStateOf(.5f)
    var savedFinishes by mutableStateOf(openingGrid)
    var linkedDetail by mutableStateOf(false)
    internal var pinLayout by mutableStateOf(PinnedLayout.SIDE)
    var pinned by mutableStateOf<Edit?>(null)
    var pinName by mutableStateOf("")
    internal var balance by mutableStateOf(emptyList<BalanceChoice>())
    internal var pendingSample by mutableStateOf<Offset?>(null)
    internal var suggesting by mutableStateOf(false)
    internal var notice by mutableStateOf<String?>(null)
    internal var decision by mutableStateOf<Decision?>(null)

    fun suggestBalance() { suggesting = true }
    fun message(text: String) { notice = text }

    internal fun select(next: ScanMode) {
        mode = next
        actualPixels = false
        transform = StageTransform()
        cancelPreview()
        bypass = false
        placingSecond = false
        sampling = false
        maskZone = -1
        if (next == ScanMode.OUTPUTS || next == ScanMode.PINNED) loupe = false
    }

    internal fun ensureCanvas() {
        if (mode != ScanMode.ADJUSTED || bypass) {
            mode = ScanMode.ADJUSTED
            bypass = false
        }
    }

    internal fun live(f: ScanFinish = finish, base: Edit = draft): Edit {
        val key = base.scanStorageKey(stock)
        return base.copy(scans = if (f == ScanFinish.identity) base.scans - key else base.scans + (key to f))
    }

    fun preview(next: ScanFinish) { audition = next }
    fun cancelPreview() { audition = null }
    fun commit(next: ScanFinish) = change(live(next))
    fun reset() = commit(ScanFinish())

    internal fun change(next: Edit) {
        cancelPreview()
        if (next == draft) return
        past.add(draft)
        if (past.size > 80) past.removeAt(0)
        future.clear()
        draft = next
    }

    fun undo() {
        cancelPreview()
        if (canUndo) { future.add(draft); draft = past.removeAt(past.lastIndex) }
    }
    fun redo() {
        cancelPreview()
        if (canRedo) { past.add(draft); draft = future.removeAt(future.lastIndex) }
    }

    internal fun paper(p: PrintPaper): Edit =
        draft.copy(paper = p.code.takeUnless { it == (stock.defaultPaper ?: "endura") })

    fun choose(p: PrintPaper) {
        if (stock.paper && p.code != outputId) change(paper(p))
    }

    /** Preserve every output, including explicit resets, with a single Develop undo step. */
    fun result(): Edit {
        val clean = draft.copy(scans = draft.scans.filterValues { !it.isIdentity })
        val hold = clean.assisted && (clean.paper != entry.paper || clean.frozen != null)
        return if (hold) clean.copy(frozen = clean.frozen ?: decision) else clean
    }
}
