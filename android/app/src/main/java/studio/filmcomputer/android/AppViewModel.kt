package studio.filmcomputer.android

import android.Manifest
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import studio.filmcomputer.android.core.CURRENT_RAW_NOISE_VERSION
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.CameraShotFilename
import studio.filmcomputer.android.core.CaptureCombo
import studio.filmcomputer.android.core.Catalog
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.DarkroomEngine
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.DevelopStripKey
import studio.filmcomputer.android.core.DngSaveDestination
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.EditBackupManager
import studio.filmcomputer.android.core.ExportFormat
import studio.filmcomputer.android.core.ExportResult
import studio.filmcomputer.android.core.ExportSaveDestination
import studio.filmcomputer.android.core.FilmRoll
import studio.filmcomputer.android.core.FilmStoragePaths
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.LibraryIndex
import studio.filmcomputer.android.core.LibraryStore
import studio.filmcomputer.android.core.MaterialsManager
import studio.filmcomputer.android.core.PrintSaveDestination
import studio.filmcomputer.android.core.RecipeCodec
import studio.filmcomputer.android.core.ShaderLuts
import studio.filmcomputer.android.core.Stock
import studio.filmcomputer.android.core.StockLabVariation
import studio.filmcomputer.android.core.VirtualStock
import studio.filmcomputer.android.ui.PhotoStageGeometry
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

sealed class Route {
    data object Library : Route()
    data class RollDetail(val rollId: String) : Route()
    data class Develop(val frameId: String, val scopeIds: List<String>) : Route()
    data object Camera : Route()
}

class AppViewModel(application: Application) : AndroidViewModel(application) {
    val materials = MaterialsManager(application)
    val store = LibraryStore(application)
    val engine = DarkroomEngine(application, materials, store)
    val editBackup = EditBackupManager(application)
    private val prefs = application.getSharedPreferences("fc_prefs", Context.MODE_PRIVATE)
    var linkedFolderPath by mutableStateOf(editBackup.linkedFolderDisplayName())
        private set
    var linkedDocsPath by mutableStateOf(editBackup.linkedDocsDisplayName())
        private set
    var recoverableExternalCount by mutableIntStateOf(0)
        private set
    var dismissedRecoveryBanner by mutableStateOf(false)
        private set
    var needsDocumentsSidecarRecovery by mutableStateOf(false)
        private set
    private var autoRestoreAttempted = false

    var isReady by mutableStateOf(false)
        private set
    var initError by mutableStateOf<String?>(null)
        private set
    var catalog by mutableStateOf<Catalog?>(null)
        private set

    var route by mutableStateOf<Route>(Route.Library)
    var frames by mutableStateOf<List<Frame>>(emptyList())
        private set
    var index by mutableStateOf(LibraryIndex())
        private set
    var virtualStocks by mutableStateOf<List<VirtualStock>>(emptyList())
        private set

    val edits = mutableStateMapOf<String, Edit>()
    val thumbs = mutableStateMapOf<String, Bitmap?>()
    val previews = mutableStateMapOf<String, Bitmap>()

    var statusMessage by mutableStateOf<String?>(null)
    var importProgress by mutableStateOf<String?>(null)

    private data class PreviewEntry(
        val edit: Edit,
        val decision: Decision?,
        val bitmap: Bitmap,
    )

    private val previewEntries = LinkedHashMap<String, PreviewEntry>(8, 0.75f, true)

    // Active Develop state
    var activeDecision by mutableStateOf(Decision())
        private set
    var activePreview by mutableStateOf<Bitmap?>(null)
        private set
    var compareBitmap by mutableStateOf<Bitmap?>(null)
        private set
    var stripBitmaps by mutableStateOf<List<Pair<Double, Bitmap?>>>(emptyList())
        private set
    var activeAxis by mutableStateOf(Control.EXPOSURE)
        private set

    fun selectAxis(frame: Frame, edit: Edit, axis: Control) {
        if (activeAxis == axis) return
        activeAxis = axis
        // A film stop cannot be reused as a print or color correction while the new strip renders.
        lastStripKey = null
        stripBitmaps = emptyList()
        scheduleStripRender(frame, edit)
    }

    val stripCenters = mutableStateMapOf<Control, Double>()
    var isRendering by mutableStateOf(false)
        private set

    private val undoStacks = mutableMapOf<String, ArrayDeque<Edit>>()
    private val redoStacks = mutableMapOf<String, ArrayDeque<Edit>>()
    var undoVersion by mutableIntStateOf(0)
        private set

    private var renderJob: Job? = null
    private var previewJob: Job? = null
    private var pendingPreview: Pair<Frame, Edit>? = null
    private var stripJob: Job? = null
    private var lastStripKey: DevelopStripKey? = null
    private var prefetchJob: Job? = null
    private var renderGeneration = 0L
    private val editBackupJobs = mutableMapOf<String, Job>()
    private var metaBackupJob: Job? = null

    // Camera mode state
    var cameraEdit by mutableStateOf(Edit(index = 0))
    var cameraAspect by mutableStateOf(CameraAspect.XPAN_65_24)
    var cameraCombo by mutableStateOf(CaptureCombo.RAW_HEIC)
    var cameraPrintDestination by mutableStateOf(PrintSaveDestination.CAMERA_DEVELOPED)
    var cameraDngDestination by mutableStateOf(DngSaveDestination.PICTURES_RAW)
    var exportDestination by mutableStateOf(ExportSaveDestination.EXPORTS)
    var cameraLiveFx by mutableStateOf(true)
    var cameraLabTech by mutableStateOf(false)
    var cameraSaveSidecar by mutableStateOf(false)
    var cameraShowGrid by mutableStateOf(true)
    var cameraLensZoom by mutableStateOf("1×")
    var cameraRawMpLabel by mutableStateOf<String?>(null)
    var cameraActiveRollId by mutableStateOf<String?>(null)
    var cameraShaderLuts by mutableStateOf<ShaderLuts?>(null)
        private set
    var cameraDevelopingCount by mutableIntStateOf(0)
        private set
    var lastCapturedFrameId by mutableStateOf<String?>(null)
    var lastCapturedGalleryUri by mutableStateOf<Uri?>(null)
        private set
    var lastCapturedGalleryMime by mutableStateOf<String?>(null)
        private set
    var lastCapturedThumb by mutableStateOf<Bitmap?>(null)
        private set
    var shutterTrigger by mutableIntStateOf(0)

    init {
        engine.linkedSourceResolver = { f -> editBackup.findMediaUriInLinkedTree(f) }
        engine.onFrameMetadataUpdated = { updated ->
            viewModelScope.launch(Dispatchers.Main) {
                frames = frames.map { if (it.id == updated.id) updated else it }
            }
        }
        viewModelScope.launch {
            runCatching {
                val cat = materials.ensureReady()
                withContext(Dispatchers.IO) { engine.cleanupCacheOnStartup() }
                val loadedFrames = withContext(Dispatchers.IO) { store.loadFrames() }
                val loadedIndex = withContext(Dispatchers.IO) { store.loadIndex(loadedFrames.map { it.id }.toSet()) }
                val loadedVirtual = withContext(Dispatchers.IO) { store.loadVirtualStocks() }

                catalog = cat
                frames = loadedFrames
                index = loadedIndex
                virtualStocks = loadedVirtual

                // Restore full persistent camera rig (stock, filter, finish, paper, one-light, virtual stock, lens, roll)
                val savedStockIdx = prefs.getInt("cam_stock", 0).coerceIn(0, cat.stocks.lastIndex.coerceAtLeast(0))
                val restoredCamEdit = prefs.getString("cam_edit_json", null)?.let { raw ->
                    runCatching {
                        val jsonObj = org.json.JSONObject(raw)
                        val decoded = store.decodeEdit(jsonObj, defaultIndex = savedStockIdx)
                        val clampedIdx = decoded.index.coerceIn(0, cat.stocks.lastIndex.coerceAtLeast(0))
                        val stock = cat.stocks[clampedIdx]
                        val validVirtual = decoded.virtual?.takeIf { it.validFor(stock, cat) }
                        val upgradeFidelity = !jsonObj.has("asymmetricDir")
                        decoded.copy(
                            index = clampedIdx,
                            virtual = validVirtual,
                            crop = null,
                            manual = emptyMap(),
                            pins = emptySet(),
                            frozen = null,
                            subject = null,
                            highlightRecovery = if (upgradeFidelity) true else decoded.highlightRecovery,
                            asymmetricDir = if (upgradeFidelity) true else decoded.asymmetricDir,
                            twoPopGrain = if (upgradeFidelity) true else decoded.twoPopGrain,
                            bayerChromaClean = if (upgradeFidelity) true else decoded.bayerChromaClean,
                        )
                    }.getOrNull()
                } ?: Edit(index = savedStockIdx)
                val savedAspect = runCatching { CameraAspect.valueOf(prefs.getString("cam_aspect", CameraAspect.XPAN_65_24.name)!!) }
                    .getOrDefault(CameraAspect.XPAN_65_24)
                val savedCombo = runCatching { CaptureCombo.valueOf(prefs.getString("cam_combo", CaptureCombo.RAW_HEIC.name)!!) }
                    .getOrDefault(CaptureCombo.RAW_HEIC)
                val savedPrintDest = runCatching { PrintSaveDestination.valueOf(prefs.getString("cam_print_dest_v2", PrintSaveDestination.CAMERA_DEVELOPED.name)!!) }
                    .getOrDefault(PrintSaveDestination.CAMERA_DEVELOPED)
                val savedDngDest = runCatching { DngSaveDestination.valueOf(prefs.getString("cam_dng_dest", DngSaveDestination.PICTURES_RAW.name)!!) }
                    .getOrDefault(DngSaveDestination.PICTURES_RAW)
                val savedExportDest = runCatching { ExportSaveDestination.valueOf(prefs.getString("export_dest", ExportSaveDestination.EXPORTS.name)!!) }
                    .getOrDefault(ExportSaveDestination.EXPORTS)
                cameraEdit = restoredCamEdit
                cameraAspect = savedAspect
                cameraCombo = savedCombo
                cameraPrintDestination = savedPrintDest
                cameraDngDestination = savedDngDest
                exportDestination = savedExportDest
                cameraLiveFx = prefs.getBoolean("cam_live_fx", true)
                cameraLabTech = prefs.getBoolean("cam_lab_tech", false)
                cameraSaveSidecar = prefs.getBoolean("cam_sidecar", false)
                cameraShowGrid = prefs.getBoolean("cam_grid", true)
                cameraLensZoom = prefs.getString("cam_lens_zoom", "1×") ?: "1×"
                cameraRawMpLabel = prefs.getString("cam_raw_mp", null)
                val savedRoll = prefs.getString("cam_active_roll", null)
                cameraActiveRollId = savedRoll?.takeIf { rid -> loadedIndex.rolls.any { it.id == rid } }
                isReady = true
                refreshCameraShaderLuts()
                deduplicateInternalOriginals()
            }.onFailure { e ->
                Log.e("AppViewModel", "Init failed", e)
                initError = e.message ?: "Failed to initialize Film Computer."
            }
        }
    }

    fun showMessage(msg: String) {
        statusMessage = msg
    }

    fun clearMessage() {
        statusMessage = null
    }

    fun frameById(id: String): Frame? = frames.firstOrNull { it.id == id }

    fun editFor(frame: Frame): Edit {
        return edits.getOrPut(frame.id) {
            val roll = index.rollFor(frame.id)
            val cat = engine.catalog
            val defaultIdx = if (roll != null) cat.indexOfStock(roll.stockId) else 0
            store.loadEdit(frame, cat, defaultIdx)
        }
    }

    fun canUndo(frameId: String): Boolean {
        @Suppress("UNUSED_EXPRESSION") undoVersion
        return undoStacks[frameId]?.isNotEmpty() == true
    }

    fun canRedo(frameId: String): Boolean {
        @Suppress("UNUSED_EXPRESSION") undoVersion
        return redoStacks[frameId]?.isNotEmpty() == true
    }

    fun updateEdit(frame: Frame, recordUndo: Boolean = true, replay: Boolean = false, transform: (Edit) -> Edit) {
        val old = editFor(frame)
        var updated = transform(old)
        val anchorChanged = if (updated.autoExposure) {
            old.daylightGate(engine.catalog) != updated.daylightGate(engine.catalog) ||
                old.rawBradford != updated.rawBradford ||
                old.rawNoiseMode(engine.catalog.stocks.getOrNull(old.index)) !=
                    updated.rawNoiseMode(engine.catalog.stocks.getOrNull(updated.index)) ||
                kotlin.math.abs(old.lensShading - updated.lensShading) > 1e-4
        } else {
            old.rawExposure != updated.rawExposure ||
                old.cameraExposure(frame, engine.catalog) != updated.cameraExposure(frame, engine.catalog)
        }
        if (!replay && (old.autoExposure != updated.autoExposure || anchorChanged)) {
            updated = updated.copy(recipeAnchor = null, frozen = null)
        }
        if (updated == old) return
        if (recordUndo) {
            val stack = undoStacks.getOrPut(frame.id) { ArrayDeque() }
            stack.addLast(old)
            if (stack.size > 50) stack.removeFirst()
            redoStacks[frame.id]?.clear()
            undoVersion++
        }
        edits[frame.id] = updated
        viewModelScope.launch(Dispatchers.IO) { store.saveEdit(frame.id, updated) }
        scheduleEditBackup(frame, updated)
        thumbs.remove(frame.id)

        val r = route
        val isActiveDevelop = r is Route.Develop && r.frameId == frame.id
        invalidatePreview(frame.id, keepDisplayed = isActiveDevelop)
        if (isActiveDevelop) {
            scheduleDevelopRender(frame, updated)
        }
    }

    fun resetRawExposure(frame: Frame) {
        if (!frame.isRaw(engine.catalog)) return
        stripCenters[Control.EXPOSURE] = 0.0
        updateEdit(frame) { it.resetRawExposure() }
    }

    fun undo(frame: Frame) {
        val stack = undoStacks[frame.id] ?: return
        if (stack.isEmpty()) return
        val prev = stack.removeLast()
        val cur = editFor(frame)
        redoStacks.getOrPut(frame.id) { ArrayDeque() }.addLast(cur)
        edits[frame.id] = prev
        undoVersion++
        viewModelScope.launch(Dispatchers.IO) { store.saveEdit(frame.id, prev) }
        scheduleEditBackup(frame, prev)
        thumbs.remove(frame.id)
        invalidatePreview(frame.id, keepDisplayed = true)
        scheduleDevelopRender(frame, prev)
    }

    fun redo(frame: Frame) {
        val stack = redoStacks[frame.id] ?: return
        if (stack.isEmpty()) return
        val next = stack.removeLast()
        val cur = editFor(frame)
        undoStacks.getOrPut(frame.id) { ArrayDeque() }.addLast(cur)
        edits[frame.id] = next
        undoVersion++
        viewModelScope.launch(Dispatchers.IO) { store.saveEdit(frame.id, next) }
        scheduleEditBackup(frame, next)
        thumbs.remove(frame.id)
        invalidatePreview(frame.id, keepDisplayed = true)
        scheduleDevelopRender(frame, next)
    }

    private fun cachePreview(
        frameId: String,
        edit: Edit,
        decision: Decision?,
        bitmap: Bitmap,
        protectIds: Set<String> = emptySet(),
    ) {
        previewEntries[frameId] = PreviewEntry(edit, decision, bitmap)
        previews[frameId] = bitmap
        val activeId = (route as? Route.Develop)?.frameId
        while (previewEntries.size > MAX_CACHED_PREVIEWS) {
            val evictKey = previewEntries.keys.firstOrNull { k ->
                k != frameId && k != activeId && k !in protectIds
            } ?: break
            previewEntries.remove(evictKey)
            previews.remove(evictKey)
        }
    }

    private fun invalidatePreview(frameId: String, keepDisplayed: Boolean) {
        previewEntries.remove(frameId)
        if (!keepDisplayed) previews.remove(frameId)
    }

    fun onScanClosed() {
        viewModelScope.launch { engine.clearScanCache() }
    }

    fun onDevelopClosed() {
        renderJob?.cancel()
        previewJob?.cancel()
        pendingPreview = null
        stripJob?.cancel()
        lastStripKey = null
        prefetchJob?.cancel()
        renderGeneration++
        isRendering = false
        compareBitmap = null
        stripBitmaps = emptyList()
        activePreview = null
        previewEntries.clear()
        previews.clear()
        viewModelScope.launch { engine.clearInteractivePreviewCache() }
    }

    fun clearCompareBitmap() {
        compareBitmap = null
    }

    fun openDevelop(frameId: String, scopeIds: List<String>? = null, renderDelayMs: Long = 0L) {
        val frame = frameById(frameId) ?: return
        val rawScope = scopeIds ?: frames.map { it.id }
        val scope = PhotoStageGeometry.resolveScope(frameId, rawScope, frames.map { it.id }.toSet())
        val edit = editFor(frame)
        val stock = catalog?.stocks?.getOrNull(edit.index)
        val switchingFrame = (route as? Route.Develop)?.frameId != frameId
        if (activeAxis == Control.PAPER && stock?.hasPaper != true) activeAxis = Control.EXPOSURE
        stripCenters.clear()
        // Remember recent in roll
        index.rollFor(frameId)?.let { roll ->
            if (roll.recent.firstOrNull() != frameId) {
                val newRecent = (listOf(frameId) + roll.recent.filter { it != frameId }).take(16)
                saveIndex(index.copy(rolls = index.rolls.map { if (it.id == roll.id) it.copy(recent = newRecent) else it }))
            }
        }
        route = Route.Develop(frameId, scope)
        if (switchingFrame) {
            lastStripKey = null
            stripBitmaps = emptyList()
            compareBitmap = null
            val cached = previewEntries[frameId]?.takeIf { it.edit == edit }
            if (cached == null && previewEntries[frameId]?.edit != edit) {
                previews.remove(frameId)
            }
            activeDecision = cached?.decision ?: edit.frozen ?: Decision()
            activePreview = cached?.bitmap ?: thumbs[frameId]
        }
        scheduleDevelopRender(frame, edit, delayMs = renderDelayMs, scopeIds = scope)
    }

    fun openCamera(fromEdit: Edit? = null) {
        if (route is Route.Develop) onDevelopClosed()
        if (fromEdit != null) {
            // Shoot this stock carries the film setup, not the photograph's Scan drafts.
            val clean = fromEdit.copy(
                crop = null, manual = emptyMap(), pins = emptySet(), frozen = null,
                subject = null, recipeAnchor = null, scans = emptyMap(), slideView = "lab_scan",
            )
            cameraEdit = clean
            persistCameraEdit(clean)
            refreshCameraShaderLuts()
        }
        route = Route.Camera
    }

    /**
     * Conflated live preview for continuous drags (Vernier ruler, Color Head, strip sweep).
     * Never starves under 60–120 Hz touch events: keeps at most one interactive render in
     * flight plus one replaceable latest edit, runs on the dedicated interactive lane with
     * C++ CpuPreview caching at 960 px, and pauses strip/neighbor background work while dragging.
     */
    fun previewDevelop(frame: Frame, previewEdit: Edit) {
        renderJob?.cancel()
        stripJob?.cancel()
        prefetchJob?.cancel()
        pendingPreview = frame to previewEdit
        if (previewJob?.isActive == true) return
        val gen = ++renderGeneration
        previewJob = viewModelScope.launch {
            try {
                while (true) {
                    val next = pendingPreview ?: break
                    pendingPreview = null
                    val (f, e) = next
                    if ((route as? Route.Develop)?.frameId != f.id) break
                    val decision = engine.resolveDecision(f, e)
                    val bmp = engine.renderInteractivePreview(f, e, decision, maxEdge = 960, applyCrop = true)
                    if ((route as? Route.Develop)?.frameId == f.id && gen == renderGeneration) {
                        activeDecision = decision
                        if (bmp != null) activePreview = bmp
                    }
                }
            } catch (e: Exception) {
                if (e !is kotlinx.coroutines.CancellationException) {
                    Log.w("AppViewModel", "Interactive preview skipped", e)
                }
            } finally {
                if (pendingPreview != null && gen == renderGeneration) {
                    val retry = pendingPreview!!
                    pendingPreview = null
                    previewDevelop(retry.first, retry.second)
                }
            }
        }
    }

    fun scheduleDevelopRender(frame: Frame, edit: Edit, delayMs: Long = 0L, scopeIds: List<String>? = null) {
        pendingPreview = null
        previewJob?.cancel()
        renderJob?.cancel()
        stripJob?.cancel()
        prefetchJob?.cancel()
        val activeScope = scopeIds ?: (route as? Route.Develop)?.scopeIds ?: frames.map { it.id }
        val gen = ++renderGeneration

        val cached = previewEntries[frame.id]?.takeIf { it.edit == edit }
        if (cached != null) {
            isRendering = false
            val decision = cached.decision ?: activeDecision
            activeDecision = decision
            activePreview = cached.bitmap
            previews[frame.id] = cached.bitmap
            scheduleStripRender(frame, edit, decision, scopeIds = activeScope)
            return
        }

        renderJob = viewModelScope.launch {
            if (delayMs > 0) delay(delayMs)
            isRendering = true
            try {
                val decision = engine.resolveDecision(frame, edit)
                val bmp = engine.renderInteractivePreview(frame, edit, decision, maxEdge = 1440, applyCrop = true)
                if (bmp != null && editFor(frame) == edit) {
                    val protected = buildSet {
                        add(frame.id)
                        addAll(PhotoStageGeometry.neighborIds(frame.id, activeScope))
                    }
                    cachePreview(frame.id, edit, decision, bmp, protectIds = protected)
                }
                if (gen == renderGeneration && (route as? Route.Develop)?.frameId == frame.id) {
                    activeDecision = decision
                    if (bmp != null) activePreview = bmp
                    scheduleStripRender(frame, edit, decision, scopeIds = activeScope)
                }
            } catch (e: Exception) {
                if (e !is kotlinx.coroutines.CancellationException) {
                    Log.e("AppViewModel", "Render error", e)
                    showMessage(e.message ?: "Render failed.")
                }
            } finally {
                if (gen == renderGeneration) isRendering = false
            }
        }
    }

    fun scheduleStripRender(
        frame: Frame,
        edit: Edit,
        decision: Decision = activeDecision,
        scopeIds: List<String>? = null,
    ) {
        stripJob?.cancel()
        prefetchJob?.cancel()
        val axis = activeAxis
        val value = edit.offset(axis)
        val center = axis.alignCenter(stripCenters[axis], value)
        stripCenters[axis] = center
        val stops = axis.stops(center, value)
        val activeScope = scopeIds ?: (route as? Route.Develop)?.scopeIds ?: emptyList()
        val stripKey = DevelopStripKey.from(frame.id, edit, axis, stops, decision)
        if (lastStripKey == stripKey && stripBitmaps.size == stops.size) {
            scheduleNeighborPrefetch(frame.id, activeScope)
            return
        }

        stripJob = viewModelScope.launch {
            delay(40)
            val results = stops.map { stop ->
                val trial = edit.copy(manual = edit.manual + (axis to stop))
                val bmp = engine.renderThumbnail(frame, trial, decision, maxEdge = 240)
                stop to bmp
            }
            if ((route as? Route.Develop)?.frameId == frame.id && activeAxis == axis) {
                stripBitmaps = results
                lastStripKey = stripKey
                scheduleNeighborPrefetch(frame.id, activeScope)
            }
        }
    }

    private fun scheduleNeighborPrefetch(activeFrameId: String, scopeIds: List<String>) {
        prefetchJob?.cancel()
        val neighbors = PhotoStageGeometry.neighborIds(activeFrameId, scopeIds)
        if (neighbors.isEmpty()) return
        prefetchJob = viewModelScope.launch {
            delay(120)
            val protected = buildSet {
                add(activeFrameId)
                addAll(neighbors)
            }
            for (nId in neighbors) {
                if ((route as? Route.Develop)?.frameId != activeFrameId) return@launch
                val nFrame = frameById(nId) ?: continue
                val nEdit = editFor(nFrame)
                if (previewEntries[nId]?.edit == nEdit) continue
                try {
                    val decision = engine.resolveDecision(nFrame, nEdit)
                    val bmp = engine.renderPreview(nFrame, nEdit, decision, maxEdge = 1440, applyCrop = true)
                    if (bmp != null && editFor(nFrame) == nEdit) {
                        cachePreview(nId, nEdit, decision, bmp, protectIds = protected)
                    }
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.w("AppViewModel", "Neighbor prefetch skipped for ${nFrame.name}", e)
                }
            }
        }
    }

    suspend fun renderCompareTarget(frame: Frame, edit: Edit, neutral: Boolean) {
        val cat = catalog ?: return
        val target = if (neutral) {
            val baseIndex = cat.stocks.indexOfFirst { it.id == "natural" }.takeIf { it >= 0 } ?: cat.indexOfStock("neutral")
            edit.copy(index = baseIndex, assisted = false, lensFilter = null, filter81c = false, virtual = null)
        } else edit.copy(assisted = false)
        val bmp = engine.renderPreview(frame, target, Decision(), maxEdge = 1080, applyCrop = true)
        if ((route as? Route.Develop)?.frameId == frame.id) {
            compareBitmap = bmp
        }
    }

    fun ensureThumb(frame: Frame) {
        if (thumbs.containsKey(frame.id)) return
        thumbs[frame.id] = null
        val edit = editFor(frame)
        viewModelScope.launch {
            val bmp = engine.getOrCreateContactThumb(frame, edit)
            thumbs[frame.id] = bmp
        }
    }

    // ---- Library & Rolls ----

    private fun scheduleEditBackup(frame: Frame, edit: Edit, delayMs: Long = 650L) {
        editBackupJobs[frame.id]?.cancel()
        editBackupJobs[frame.id] = viewModelScope.launch(Dispatchers.IO) {
            if (delayMs > 0) delay(delayMs)
            runCatching {
                val json = engine.encodeRecipe(frame, edit)
                editBackup.writeFrameSidecar(frame, json)
            }.onFailure { Log.w("AppViewModel", "Live edit backup skipped for ${frame.name}", it) }
        }
    }

    private fun scheduleLibraryMetaBackup() {
        metaBackupJob?.cancel()
        metaBackupJob = viewModelScope.launch(Dispatchers.IO) {
            delay(500L)
            runCatching {
                editBackup.writeLibraryMetadata(
                    store.readIndexJsonText(),
                    store.readVirtualStocksJsonText(),
                )
            }.onFailure { Log.w("AppViewModel", "Library metadata backup skipped", it) }
        }
    }

    private fun saveIndex(newIndex: LibraryIndex) {
        index = newIndex
        viewModelScope.launch(Dispatchers.IO) {
            store.saveIndex(newIndex)
            scheduleLibraryMetaBackup()
        }
    }

    fun togglePick(frameId: String) {
        val next = if (frameId in index.picks) index.picks - frameId else index.picks + frameId
        saveIndex(index.copy(picks = next))
    }

    fun createRoll(name: String, stockId: String, frameIds: List<String> = emptyList()): FilmRoll {
        val roll = FilmRoll(
            id = UUID.randomUUID().toString(),
            name = name.ifBlank { index.nextRollName() },
            createdMs = System.currentTimeMillis(),
            frames = frameIds.distinct(),
            stockId = stockId,
        )
        val cleaned = index.rolls.mapNotNull { r ->
            val rem = r.frames.filter { it !in frameIds }
            if (rem.isEmpty()) null else r.copy(frames = rem)
        }
        saveIndex(index.copy(rolls = listOf(roll) + cleaned))
        return roll
    }

    fun renameRoll(rollId: String, newName: String) {
        if (newName.isBlank()) return
        saveIndex(index.copy(rolls = index.rolls.map { if (it.id == rollId) it.copy(name = newName.trim()) else it }))
    }

    fun addFramesToRoll(rollId: String, frameIds: Collection<String>) {
        val set = frameIds.toSet()
        val updated = index.rolls.mapNotNull { r ->
            when {
                r.id == rollId -> r.copy(frames = (r.frames + frameIds).distinct())
                else -> {
                    val rem = r.frames.filter { it !in set }
                    if (rem.isEmpty()) null else r.copy(frames = rem)
                }
            }
        }
        saveIndex(index.copy(rolls = updated))
    }

    fun makeSingles(frameIds: Collection<String>) {
        val set = frameIds.toSet()
        val updated = index.rolls.mapNotNull { r ->
            val rem = r.frames.filter { it !in set }
            if (rem.isEmpty()) null else r.copy(frames = rem)
        }
        saveIndex(index.copy(rolls = updated))
        frameIds.forEach { id ->
            frameById(id)?.let { f -> updateEdit(f, recordUndo = false) { it.copy(individualStock = false) } }
        }
    }

    fun setRollStock(rollId: String, stockId: String, applyToAll: Boolean) {
        val cat = catalog ?: return
        val stockIdx = cat.indexOfStock(stockId)
        val roll = index.rolls.firstOrNull { it.id == rollId } ?: return
        saveIndex(index.copy(rolls = index.rolls.map { if (it.id == rollId) it.copy(stockId = stockId) else it }))
        for (fid in roll.frames) {
            val f = frameById(fid) ?: continue
            val e = editFor(f)
            if (applyToAll || !e.individualStock) {
                updateEdit(f, recordUndo = false) {
                    it.copy(
                        index = stockIdx, individualStock = false, virtual = null, paper = null, frozen = null,
                        highlightRecovery = true, asymmetricDir = true, twoPopGrain = true, bayerChromaClean = true,
                    )
                }
            }
        }
    }

    fun deleteFrames(frameIds: Collection<String>) {
        val set = frameIds.toSet()
        frames = frames.filter { it.id !in set }
        if (frames.isEmpty()) {
            prefs.edit().putBoolean("user_emptied_library", true).apply()
        }
        set.forEach { id ->
            edits.remove(id)
            thumbs.remove(id)
            previewEntries.remove(id)
            previews.remove(id)
            undoStacks.remove(id)
            redoStacks.remove(id)
        }
        val updatedRolls = index.rolls.mapNotNull { r ->
            val rem = r.frames.filter { it !in set }
            if (rem.isEmpty()) null else r.copy(frames = rem, recent = r.recent.filter { it !in set })
        }
        saveIndex(LibraryIndex(updatedRolls, index.picks - set))
        viewModelScope.launch(Dispatchers.IO) {
            set.forEach {
                store.deleteFrame(it)
                engine.deleteFrameCaches(it)
            }
        }
        val r = route
        if (r is Route.Develop && r.frameId in set) route = Route.Library
    }

    fun hasMediaReadPermission(): Boolean {
        val app = getApplication<Application>()
        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_IMAGES
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return ContextCompat.checkSelfPermission(app, perm) == PackageManager.PERMISSION_GRANTED
    }

    fun dismissRecoveryBanner() {
        dismissedRecoveryBanner = true
    }

    fun dismissDocumentsSidecarRecovery() {
        needsDocumentsSidecarRecovery = false
    }

    private data class ExternalMediaCandidate(
        val uri: Uri,
        val displayName: String,
        val relativePath: String?,
        val dateTakenMs: Long?,
    )

    private fun collectExternalMediaCandidates(): List<ExternalMediaCandidate> {
        val byName = LinkedHashMap<String, ExternalMediaCandidate>()
        for (e in editBackup.listRestorableMediaEntries()) {
            val guessedRel = if (e.displayName.startsWith("FC_") && e.displayName.endsWith(".dng", ignoreCase = true)) {
                FilmStoragePaths.CAMERA_RAW
            } else {
                FilmStoragePaths.ROLL
            }
            byName.putIfAbsent(
                e.displayName.lowercase(Locale.US),
                ExternalMediaCandidate(e.uri, e.displayName, guessedRel, null),
            )
        }
        for (e in engine.listGalleryMedia(listOf(FilmStoragePaths.CAMERA_RAW, FilmStoragePaths.ROLL))) {
            val key = e.displayName.lowercase(Locale.US)
            val cleanRel = e.relativePath.trimEnd('/').ifBlank { null }
            val existing = byName[key]
            if (existing == null) {
                byName[key] = ExternalMediaCandidate(e.uri, e.displayName, cleanRel, e.dateTakenMs)
            } else {
                byName[key] = existing.copy(
                    relativePath = cleanRel ?: existing.relativePath,
                    dateTakenMs = existing.dateTakenMs ?: e.dateTakenMs,
                )
            }
        }
        return byName.values.toList()
    }

    /**
     * Migrates any legacy frames that still hold a redundant internal copy in `files/Library/Frames/`
     * to reference their verified (SHA-256 + byte-size matched) external file in `Pictures/Film Computer/`,
     * then removes the duplicate internal copy.
     */
    private fun deduplicateInternalOriginals() {
        viewModelScope.launch {
            val updates = withContext(Dispatchers.IO) {
                val candidates = collectExternalMediaCandidates()
                    .associateBy { it.displayName.lowercase(Locale.US) }
                val changed = mutableMapOf<String, Frame>()
                for (frame in frames) {
                    val local = store.frameFile(frame)
                    if (!local.exists()) continue
                    val cand = candidates[frame.externalDisplayName.lowercase(Locale.US)]
                        ?: engine.findGalleryMediaUri(frame.externalDisplayName, frame.sourceRelativePath)?.let { uri ->
                            ExternalMediaCandidate(uri, frame.externalDisplayName, frame.sourceRelativePath, null)
                        }
                        ?: continue
                    val verified = engine.sha256AndSize(cand.uri) ?: continue
                    if (verified.first == frame.id && verified.second == local.length()) {
                        val rel = cand.relativePath ?: frame.sourceRelativePath
                            ?: if (editBackup.isCameraShot(frame)) FilmStoragePaths.CAMERA_RAW else FilmStoragePaths.ROLL
                        val updated = frame.copy(
                            sourceUri = cand.uri.toString(),
                            sourceRelativePath = rel,
                            sourceSize = verified.second,
                        )
                        store.saveFrame(updated)
                        local.delete()
                        changed[frame.id] = updated
                    }
                }
                changed
            }
            if (updates.isNotEmpty()) {
                frames = frames.map { updates[it.id] ?: it }
                Log.i("AppViewModel", "Deduplicated ${updates.size} internal RAW/image copy(ies)")
            }
        }
    }

    private fun inferCameraShotEdit(frame: Frame): Edit? {
        val cat = catalog ?: return null
        val parsed = CameraShotFilename.parse(frame.name) ?: return null
        val stockIdx = cat.stocks.indexOfFirst { it.id == parsed.stockId }
        if (stockIdx < 0) return null
        val crop = parsed.aspect?.let { Framing.cameraShotCrop(frame.width, frame.height, it) } ?: frame.initialCrop
        return frame.freshEdit(cat, stockIdx).copy(crop = crop, assisted = false)
    }

    fun refreshExternalRecoveryState(autoRestoreIfEmpty: Boolean = false) {
        if (!isReady || importProgress != null) return
        viewModelScope.launch {
            val missingCount = withContext(Dispatchers.IO) {
                val candidates = collectExternalMediaCandidates()
                val existing = frames.map { "${it.name}.${it.extension}".lowercase(Locale.US) }.toSet()
                candidates.count { it.displayName.lowercase(Locale.US) !in existing }
            }
            recoverableExternalCount = missingCount
            val userEmptied = prefs.getBoolean("user_emptied_library", false)
            if (autoRestoreIfEmpty && !autoRestoreAttempted && frames.isEmpty() && !userEmptied && missingCount > 0) {
                autoRestoreAttempted = true
                restoreFromExternalStorage()
            }
        }
    }

    fun importUris(
        uris: List<Uri>,
        targetRollId: String? = null,
        openIfSingle: Boolean = true,
        archiveToExternal: Boolean = true,
        createdMsByUri: Map<Uri, Long> = emptyMap(),
        externalRelativePathByUri: Map<Uri, String> = emptyMap(),
        onComplete: ((importedCount: Int, restoredEdits: Int, missingCameraSidecars: Int) -> Unit)? = null,
    ) {
        if (uris.isEmpty()) return
        viewModelScope.launch {
            var ok = 0
            var fail = 0
            var restoredEdits = 0
            var missingCameraSidecars = 0
            val imported = mutableListOf<Frame>()
            for ((i, uri) in uris.withIndex()) {
                importProgress = "Importing ${i + 1} / ${uris.size}…"
                runCatching {
                    engine.importUri(
                        uri = uri,
                        createdMsOverride = createdMsByUri[uri],
                        externalSourceUri = if (archiveToExternal) null else uri,
                        externalRelativePath = if (archiveToExternal) null else externalRelativePathByUri[uri],
                        keepInternalCopy = archiveToExternal,
                    )
                }
                    .onSuccess { (rawFrame, isNew) ->
                        var frame = rawFrame
                        ok++
                        if (isNew) {
                            frames = (listOf(frame) + frames.filter { it.id != frame.id })
                                .sortedByDescending { it.createdMs }
                            // Auto-restore matching .film.json sidecar if present in linked folder or Documents/Film Computer/
                            val isCamShot = editBackup.isCameraShot(frame)
                            val sidecarJson = withContext(Dispatchers.IO) {
                                editBackup.findSidecarJson(frame.name, isCamShot)
                            }
                            val replayed = if (sidecarJson != null) {
                                engine.tryReplayRecipe(sidecarJson, frame)
                            } else null
                            val hadSavedEdit = withContext(Dispatchers.IO) { store.hasEdit(frame.id) }

                            if (replayed != null) {
                                edits[frame.id] = replayed
                                withContext(Dispatchers.IO) { store.saveEdit(frame.id, replayed) }
                                restoredEdits++
                            } else if (hadSavedEdit) {
                                // Preserve edit restored from Android Cloud Auto Backup
                                edits[frame.id] = editFor(frame)
                                restoredEdits++
                                if (isCamShot) missingCameraSidecars++
                            } else if (targetRollId != null) {
                                val roll = index.rolls.firstOrNull { it.id == targetRollId }
                                val stockIdx = if (roll != null && catalog != null) catalog!!.indexOfStock(roll.stockId) else 0
                                val e = frame.freshEdit(engine.catalog, stockIdx)
                                edits[frame.id] = e
                                withContext(Dispatchers.IO) { store.saveEdit(frame.id, e) }
                            } else {
                                val inferred = inferCameraShotEdit(frame)
                                if (inferred != null) {
                                    edits[frame.id] = inferred
                                    withContext(Dispatchers.IO) { store.saveEdit(frame.id, inferred) }
                                }
                                if (isCamShot) missingCameraSidecars++
                            }

                            if (archiveToExternal) {
                                // Archive one browsable copy to Pictures/Film Computer/Roll (survives uninstall),
                                // then drop the redundant internal original so only a single copy stays on disk.
                                val updatedFrame = withContext(Dispatchers.IO) {
                                    val savedUri = archiveFrameToExternalUri(frame, FilmStoragePaths.ROLL)
                                        ?: engine.findGalleryMediaUri(frame.externalDisplayName, FilmStoragePaths.ROLL)
                                            ?.takeIf { engine.sha256AndSize(it)?.first == frame.id }
                                    val linked = editBackup.linkedFolderDisplayName()
                                    if (linked != null && !linked.equals(FilmStoragePaths.ROOT, ignoreCase = true)) {
                                        runCatching {
                                            engine.withSourceFile(frame) { src ->
                                                editBackup.ensureMediaInLinkedTree(frame, src, mimeForExtension(frame.extension))
                                            }
                                        }
                                    }
                                    if (savedUri != null) {
                                        val local = store.frameFile(frame)
                                        val sz = if (frame.sourceSize > 0L) frame.sourceSize else local.length()
                                        val extBacked = frame.copy(
                                            sourceUri = savedUri.toString(),
                                            sourceRelativePath = FilmStoragePaths.ROLL,
                                            sourceSize = sz,
                                        )
                                        store.saveFrame(extBacked)
                                        local.delete()
                                        extBacked
                                    } else {
                                        frame
                                    }
                                }
                                if (updatedFrame != frame) {
                                    frame = updatedFrame
                                    frames = frames.map { if (it.id == frame.id) frame else it }
                                }
                                scheduleEditBackup(frame, editFor(frame), delayMs = 200L)
                            } else if (replayed != null && editBackup.linkedTreeUri() != null) {
                                withContext(Dispatchers.IO) {
                                    runCatching {
                                        val json = engine.encodeRecipe(frame, replayed)
                                        editBackup.writeFrameSidecarToLinkedMediaTree(frame, json)
                                    }
                                }
                            }
                        }
                        imported += frame
                    }
                    .onFailure {
                        fail++
                        Log.w("AppViewModel", "Import failed for $uri", it)
                    }
            }
            importProgress = null
            if (imported.isNotEmpty()) {
                prefs.edit().putBoolean("user_emptied_library", false).apply()
            }
            if (targetRollId != null && imported.isNotEmpty()) {
                addFramesToRoll(targetRollId, imported.map { it.id })
            }
            if (onComplete != null) {
                onComplete(ok, restoredEdits, missingCameraSidecars)
            } else {
                when {
                    fail > 0 -> showMessage("Imported $ok photograph(s) ($restoredEdits edit(s) restored); $fail failed.")
                    restoredEdits > 0 -> showMessage("Imported $ok photograph(s) and restored $restoredEdits saved edit(s).")
                }
            }
            refreshExternalRecoveryState(autoRestoreIfEmpty = false)
            if (openIfSingle && imported.size == 1 && uris.size == 1) {
                openDevelop(imported.first().id)
            }
        }
    }

    fun loadRecipeFromUri(frame: Frame, uri: Uri) {
        val cat = catalog ?: return
        viewModelScope.launch {
            runCatching {
                val text = withContext(Dispatchers.IO) {
                    getApplication<Application>().contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }
                        ?: error("Could not read recipe file.")
                }
                val replayed = engine.tryReplayRecipe(text, frame)
                    ?: error("The source meter or film revision differs from this recipe.")
                updateEdit(frame, replay = true) { replayed }
                showMessage("Recipe loaded (${replayed.stockName(cat)}).")
            }.onFailure { e ->
                showMessage(e.message ?: "Could not load recipe.")
            }
        }
    }

    fun saveVirtualStock(stock: VirtualStock) {
        virtualStocks = virtualStocks.filter { it.fingerprint != stock.fingerprint } + stock
        viewModelScope.launch(Dispatchers.IO) {
            store.saveVirtualStocks(virtualStocks)
            scheduleLibraryMetaBackup()
        }
    }

    fun deleteVirtualStock(stock: VirtualStock) {
        virtualStocks = virtualStocks.filter { it.fingerprint != stock.fingerprint }
        viewModelScope.launch(Dispatchers.IO) {
            store.saveVirtualStocks(virtualStocks)
            scheduleLibraryMetaBackup()
        }
    }

    suspend fun exportFrame(
        frame: Frame,
        format: ExportFormat,
        sidecar: Boolean,
        outputEdge: Int = 0,
        quality: Int = 96,
        preserveMetadata: Boolean = true,
    ): Result<ExportResult> {
        return runCatching {
            engine.export(
                frame, editFor(frame), format, sidecar,
                outputEdge = outputEdge, quality = quality, preserveMetadata = preserveMetadata,
            )
        }
    }

    // ---- Camera Mode ----

    private fun persistCameraEdit(edit: Edit) {
        prefs.edit()
            .putInt("cam_stock", edit.index)
            .putString("cam_edit_json", store.encodeEdit(edit).toString())
            .apply()
    }

    fun updateCameraEdit(transform: (Edit) -> Edit) {
        val next = transform(cameraEdit)
        cameraEdit = next
        persistCameraEdit(next)
        refreshCameraShaderLuts()
    }

    fun setCameraLensPreference(zoomLabel: String) {
        cameraLensZoom = zoomLabel
        prefs.edit().putString("cam_lens_zoom", zoomLabel).apply()
    }

    fun setCameraRawMpPreference(label: String?) {
        cameraRawMpLabel = label
        prefs.edit().putString("cam_raw_mp", label).apply()
    }

    fun setCameraActiveRoll(rollId: String?) {
        cameraActiveRollId = rollId
        prefs.edit().putString("cam_active_roll", rollId).apply()
    }

    fun setCameraAspectPreset(aspect: CameraAspect) {
        cameraAspect = aspect
        prefs.edit().putString("cam_aspect", aspect.name).apply()
    }

    fun setCameraComboMode(combo: CaptureCombo) {
        cameraCombo = combo
        prefs.edit().putString("cam_combo", combo.name).apply()
    }

    fun setCameraPrintDest(dest: PrintSaveDestination) {
        cameraPrintDestination = dest
        prefs.edit().putString("cam_print_dest_v2", dest.name).apply()
    }

    fun setExportDest(dest: ExportSaveDestination) {
        exportDestination = dest
        prefs.edit().putString("export_dest", dest.name).apply()
    }

    fun setCameraDngDest(dest: DngSaveDestination) {
        cameraDngDestination = dest
        prefs.edit().putString("cam_dng_dest", dest.name).apply()
    }

    fun setCameraLiveFxEnabled(enabled: Boolean) {
        cameraLiveFx = enabled
        prefs.edit().putBoolean("cam_live_fx", enabled).apply()
    }

    fun setCameraLabTechEnabled(enabled: Boolean) {
        cameraLabTech = enabled
        prefs.edit().putBoolean("cam_lab_tech", enabled).apply()
    }

    private fun mimeForExtension(ext: String): String = when (ext.lowercase(Locale.US)) {
        "dng" -> "image/x-adobe-dng"
        "jpg", "jpeg" -> "image/jpeg"
        "heic", "heif" -> "image/heic"
        "png" -> "image/png"
        "tif", "tiff" -> "image/tiff"
        else -> "image/x-dcraw"
    }

    private fun archiveFrameToExternalUri(frame: Frame, destFolder: String, existingNames: Set<String>? = null): Uri? {
        val targetName = "${frame.name}.${frame.extension}"
        if (frame.sourceRelativePath?.trimEnd('/')?.equals(destFolder.trimEnd('/'), ignoreCase = true) == true) {
            return null
        }
        val existing = existingNames ?: engine.listGalleryNames(destFolder)
        if (targetName in existing) return null
        val tmp = File(getApplication<Application>().cacheDir, targetName)
        return runCatching {
            engine.withSourceFile(frame) { src ->
                src.copyTo(tmp, overwrite = true)
                engine.saveToGallery(tmp, mimeForExtension(frame.extension), destFolder)
            }
        }.getOrNull().also { tmp.delete() }
    }

    private fun archiveFrameToExternal(frame: Frame, destFolder: String, existingNames: Set<String>? = null): Boolean =
        archiveFrameToExternalUri(frame, destFolder, existingNames) != null

    fun exportOriginalDng(frame: Frame, destFolder: String = FilmStoragePaths.CAMERA_RAW) {
        viewModelScope.launch {
            val saved = withContext(Dispatchers.IO) { archiveFrameToExternal(frame, destFolder) }
            if (saved) showMessage("Saved ${frame.name}.${frame.extension} to $destFolder.")
            else showMessage("${frame.name}.${frame.extension} is already in $destFolder.")
        }
    }

    fun linkBackupFolder(uri: Uri) {
        if (!editBackup.linkTree(uri)) {
            showMessage("Could not link folder for side-by-side backup.")
            return
        }
        linkedFolderPath = editBackup.linkedFolderDisplayName()
        if (frames.isEmpty()) {
            restoreFromExternalStorage()
        } else {
            refreshExternalRecoveryState(autoRestoreIfEmpty = false)
            syncLibraryRawsToExternal()
        }
    }

    fun unlinkBackupFolder() {
        editBackup.unlinkTree()
        linkedFolderPath = null
        showMessage("Unlinked folder. Edits continue backing up to ${FilmStoragePaths.DOCS_ROOT}.")
    }

    fun linkDocumentsBackupFolder(uri: Uri) {
        if (!editBackup.linkDocumentsTree(uri)) {
            showMessage("Could not link ${FilmStoragePaths.DOCS_ROOT} folder.")
            return
        }
        linkedDocsPath = editBackup.linkedDocsDisplayName()
        needsDocumentsSidecarRecovery = false
        recoverSidecarsFromBackup()
    }

    fun unlinkDocumentsBackupFolder() {
        editBackup.unlinkDocumentsTree()
        linkedDocsPath = null
    }

    private suspend fun mergeRestoredVirtualStocks(vsJson: String?) {
        if (vsJson == null) return
        runCatching {
            val arr = org.json.JSONArray(vsJson)
            val restoredVs = List(arr.length()) { RecipeCodec.decodeVirtualStock(arr.getJSONObject(it)) }
            val merged = (virtualStocks + restoredVs).distinctBy { it.fingerprint }
            if (merged.size > virtualStocks.size) {
                virtualStocks = merged
                withContext(Dispatchers.IO) { store.saveVirtualStocks(merged) }
            }
        }
    }

    private fun mergeRestoredIndex(idxJson: String?) {
        if (idxJson == null) return
        runCatching {
            val o = org.json.JSONObject(idxJson)
            val avail = frames.map { it.id }.toSet()
            val picks = o.optJSONArray("picks")?.let { a ->
                (0 until a.length()).map { a.getString(it) }.filter { it in avail }.toSet()
            } ?: emptySet()
            val rolls = o.optJSONArray("rolls")?.let { a ->
                List(a.length()) { i ->
                    val r = a.getJSONObject(i)
                    val fids = r.optJSONArray("frames")?.let { fa ->
                        List(fa.length()) { fa.getString(it) }.filter { it in avail }
                    } ?: emptyList()
                    if (fids.isEmpty()) null else FilmRoll(
                        id = r.optString("id", UUID.randomUUID().toString()),
                        name = r.getString("name"),
                        createdMs = r.optLong("createdMs", System.currentTimeMillis()),
                        frames = fids,
                        recent = r.optJSONArray("recent")?.let { ra ->
                            List(ra.length()) { ra.getString(it) }.filter { it in fids }
                        } ?: emptyList(),
                        stockId = r.optString("stockId", "negative"),
                    )
                }.filterNotNull()
            } ?: emptyList()
            val existingRollIds = index.rolls.map { it.id }.toSet()
            val mergedRolls = index.rolls + rolls.filter { it.id !in existingRollIds }
            val mergedPicks = index.picks + picks
            if (mergedRolls != index.rolls || mergedPicks != index.picks) {
                saveIndex(LibraryIndex(mergedRolls, mergedPicks))
            }
        }
    }

    fun restoreFromLinkedFolder() {
        restoreFromExternalStorage()
    }

    fun restoreFromExternalStorage() {
        if (editBackup.linkedTreeUri() == null && !hasMediaReadPermission()) {
            showMessage("Grant photo access or link ${FilmStoragePaths.ROOT} first.")
            return
        }
        viewModelScope.launch {
            importProgress = "Scanning Film Computer folder…"
            val (idxJson, vsJson) = withContext(Dispatchers.IO) { editBackup.readLibraryMetadata() }
            mergeRestoredVirtualStocks(vsJson)
            val candidates = withContext(Dispatchers.IO) { collectExternalMediaCandidates() }
            if (candidates.isEmpty()) {
                importProgress = null
                recoverableExternalCount = 0
                showMessage("No photos found in ${FilmStoragePaths.CAMERA_RAW} or ${FilmStoragePaths.ROLL}.")
                return@launch
            }
            val existingNames = frames.map { "${it.name}.${it.extension}".lowercase(Locale.US) }.toSet()
            val toImport = candidates.filter { it.displayName.lowercase(Locale.US) !in existingNames }
            if (toImport.isEmpty()) {
                importProgress = null
                recoverableExternalCount = 0
                mergeRestoredIndex(idxJson)
                showMessage("All ${candidates.size} photo(s) from ${FilmStoragePaths.ROOT} are already in your Library.")
                return@launch
            }
            importProgress = null
            dismissedRecoveryBanner = false
            val dateMap = buildMap {
                for (c in toImport) {
                    if (c.dateTakenMs != null) put(c.uri, c.dateTakenMs)
                }
            }
            val relMap = buildMap {
                for (c in toImport) {
                    if (c.relativePath != null) put(c.uri, c.relativePath)
                }
            }
            importUris(
                uris = toImport.map { it.uri },
                targetRollId = null,
                openIfSingle = false,
                archiveToExternal = false,
                createdMsByUri = dateMap,
                externalRelativePathByUri = relMap,
            ) { importedCount, restoredEdits, missingCameraSidecars ->
                mergeRestoredIndex(idxJson)
                if (missingCameraSidecars > 0 && editBackup.linkedDocsTreeUri() == null) {
                    needsDocumentsSidecarRecovery = true
                }
                showMessage(
                    when {
                        restoredEdits > 0 && missingCameraSidecars > 0 && editBackup.linkedDocsTreeUri() == null ->
                            "Restored $importedCount photo(s) ($restoredEdits edit(s)). Tap Recover edits to load .film.json from Documents."
                        missingCameraSidecars > 0 && editBackup.linkedDocsTreeUri() == null ->
                            "Restored $importedCount photo(s). Tap Recover edits to load .film.json from Documents."
                        restoredEdits > 0 ->
                            "Restored $importedCount photo(s) and $restoredEdits saved edit(s)."
                        else ->
                            "Restored $importedCount photo(s) from ${FilmStoragePaths.ROOT}."
                    }
                )
            }
        }
    }

    fun recoverSidecarsFromBackup() {
        viewModelScope.launch {
            importProgress = "Recovering .film.json edits…"
            val (idxJson, vsJson) = withContext(Dispatchers.IO) { editBackup.readLibraryMetadata() }
            mergeRestoredVirtualStocks(vsJson)
            var applied = 0
            val snapshot = frames
            for ((i, frame) in snapshot.withIndex()) {
                importProgress = "Checking edits ${i + 1} / ${snapshot.size}…"
                val json = withContext(Dispatchers.IO) {
                    editBackup.findSidecarJson(frame.name, editBackup.isCameraShot(frame))
                } ?: continue
                val replayed = engine.tryReplayRecipe(json, frame) ?: continue
                edits[frame.id] = replayed
                thumbs.remove(frame.id)
                invalidatePreview(frame.id, keepDisplayed = false)
                withContext(Dispatchers.IO) {
                    store.saveEdit(frame.id, replayed)
                    if (editBackup.linkedTreeUri() != null) {
                        runCatching { editBackup.writeFrameSidecarToLinkedMediaTree(frame, json) }
                    }
                }
                applied++
            }
            mergeRestoredIndex(idxJson)
            importProgress = null
            needsDocumentsSidecarRecovery = false
            showMessage(
                if (applied > 0) "Recovered $applied saved .film.json edit(s)."
                else "No matching .film.json sidecars found in backup folder."
            )
        }
    }

    fun syncLibraryRawsToExternal() {
        if (frames.isEmpty()) {
            if (index.rolls.isEmpty() && index.picks.isEmpty() && virtualStocks.isEmpty()) {
                showMessage("Library is empty. Use Restore to bring back photos from ${FilmStoragePaths.ROOT}.")
                return
            }
            viewModelScope.launch(Dispatchers.IO) {
                editBackup.writeLibraryMetadata(store.readIndexJsonText(), store.readVirtualStocksJsonText())
            }
            showMessage("Synced Library settings to ${linkedFolderPath ?: FilmStoragePaths.DOCS_ROOT}.")
            return
        }
        viewModelScope.launch {
            importProgress = "Syncing RAWs & edits…"
            val existingCam = withContext(Dispatchers.IO) { engine.listGalleryNames(FilmStoragePaths.CAMERA_RAW) }
            val existingRoll = withContext(Dispatchers.IO) { engine.listGalleryNames(FilmStoragePaths.ROLL) }
            var copiedRaw = 0
            var syncedEdits = 0
            for ((i, frame) in frames.withIndex()) {
                importProgress = "Syncing ${i + 1} / ${frames.size}…"
                val isCamShot = editBackup.isCameraShot(frame)
                val dest = if (isCamShot) FilmStoragePaths.CAMERA_RAW else FilmStoragePaths.ROLL
                val existing = if (isCamShot) existingCam else existingRoll
                val targetName = "${frame.name}.${frame.extension}"
                if (targetName !in existing) {
                    val ok = withContext(Dispatchers.IO) { archiveFrameToExternal(frame, dest, existing) }
                    if (ok) copiedRaw++
                }
                val edit = editFor(frame)
                val wroteSidecar = withContext(Dispatchers.IO) {
                    runCatching {
                        val json = engine.encodeRecipe(frame, edit)
                        editBackup.writeFrameSidecar(frame, json)
                    }.getOrDefault(false)
                }
                if (wroteSidecar) syncedEdits++
            }
            withContext(Dispatchers.IO) {
                editBackup.writeLibraryMetadata(store.readIndexJsonText(), store.readVirtualStocksJsonText())
            }
            importProgress = null
            val editDest = linkedFolderPath ?: FilmStoragePaths.DOCS_ROOT
            showMessage(
                if (copiedRaw > 0) "Synced $copiedRaw RAW(s) + $syncedEdits edit(s) to $editDest."
                else "Synced $syncedEdits edit sidecar(s) to $editDest."
            )
        }
    }

    fun setCameraSidecar(enabled: Boolean) {
        cameraSaveSidecar = enabled
        prefs.edit().putBoolean("cam_sidecar", enabled).apply()
    }

    fun setCameraGrid(enabled: Boolean) {
        cameraShowGrid = enabled
        prefs.edit().putBoolean("cam_grid", enabled).apply()
    }

    fun refreshCameraShaderLuts() {
        viewModelScope.launch {
            if (!isReady) return@launch
            cameraShaderLuts = runCatching { engine.extractShaderLuts(cameraEdit) }
                .onFailure { Log.e("AppViewModel", "Failed to extract camera shader LUTs", it) }
                .getOrNull()
        }
    }

    // Called by SpectralCameraController when a capture (RAW DNG or JPEG fallback) has been written to tempFile.
    fun onCameraCaptured(
        tempFile: File,
        isRaw: Boolean,
        shotEdit: Edit,
        shotAspect: CameraAspect,
        shotCombo: CaptureCombo,
        printDest: PrintSaveDestination,
        dngDest: DngSaveDestination,
        saveSidecar: Boolean,
        labTechEnabled: Boolean,
        shotEv: Float,
        rollId: String?,
    ) {
        cameraDevelopingCount++
        viewModelScope.launch {
            try {
                val cat = catalog ?: return@launch
                val stock = cat.stocks.getOrElse(shotEdit.index) { cat.stocks.first() }
                val ts = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                val aspectTag = "${shotAspect.w}x${shotAspect.h}"
                val stem = "FC_${ts}_${aspectTag}_${stock.id}"
                // A new shot gets the current input default even with a saved camera rig.
                val captureEdit = shotEdit.copy(
                    rawChromaClean = isRaw,
                    rawNoiseVersion = if (isRaw) CURRENT_RAW_NOISE_VERSION else 1,
                    rawBradford = isRaw && shotEdit.rawBradford,
                )

                if (!shotCombo.keepRaw) {
                    // HEIC-only mode: develop spectral print from the temporary capture, save print only, discard temp RAW.
                    val targetFmt = if (shotCombo.preferHeic) ExportFormat.HEIC else ExportFormat.JPEG
                    val res = engine.developTempCapture(
                        sourceFile = tempFile,
                        isRaw = isRaw,
                        stem = stem,
                        shotEdit = captureEdit,
                        shotAspect = shotAspect,
                        shotEv = shotEv,
                        labTechEnabled = labTechEnabled,
                        format = targetFmt,
                        includeSidecar = saveSidecar,
                    )
                    val savedUri = withContext(Dispatchers.IO) {
                        try {
                            val uri = engine.saveToGallery(res.file, res.actualFormat.mime, printDest.relativePath)
                            res.sidecarFile?.let { sc ->
                                editBackup.writeExportSidecar(sc.name, sc.readText())
                            }
                            uri
                        } finally {
                            res.file.parentFile?.deleteRecursively()
                        }
                    }
                    lastCapturedFrameId = null
                    lastCapturedGalleryUri = savedUri
                    lastCapturedGalleryMime = res.actualFormat.mime
                    res.thumbnail?.let { lastCapturedThumb = it }

                    if (savedUri == null) {
                        showMessage("Could not save ${res.actualFormat.label} to ${printDest.relativePath}.")
                    } else if (res.fellBackFromHeic) {
                        showMessage("HEIC encoder unavailable; saved JPEG instead.")
                    }
                    return@launch
                }

                val dngNamed = File(tempFile.parentFile, "$stem.dng")
                tempFile.renameTo(dngNamed)

                try {
                    // 1. Save uncropped DNG once to Pictures/Film Computer/Camera/RAW (survives uninstall, excluded from Google Photos)
                    val savedDngUri = dngDest.relativePath?.let { path ->
                        withContext(Dispatchers.IO) {
                            engine.saveToGallery(dngNamed, "image/x-adobe-dng", path)
                        }
                    }

                    // 2. Register in Film Computer library referencing the external DNG directly (no duplicate internal DNG copy!)
                    val (frame, _) = engine.importLocalFile(
                        sourceFile = dngNamed,
                        displayName = stem,
                        ext = "dng",
                        initialCropOverride = null,
                        externalSourceUri = savedDngUri,
                        externalRelativePath = dngDest.relativePath,
                        keepInternalCopy = (savedDngUri == null),
                    )

                    val cropRect = Framing.cameraShotCrop(frame.width, frame.height, shotAspect)
                    val finalEdit = captureEdit.copy(
                        crop = cropRect,
                        assisted = labTechEnabled,
                        frozen = null,
                        manual = shotEdit.captureOffsets(shotEv, isRaw = true),
                    )

                    frames = (listOf(frame) + frames.filter { it.id != frame.id })
                        .sortedByDescending { it.createdMs }
                    prefs.edit().putBoolean("user_emptied_library", false).apply()
                    edits[frame.id] = finalEdit
                    withContext(Dispatchers.IO) { store.saveEdit(frame.id, finalEdit) }
                    scheduleEditBackup(frame, finalEdit, delayMs = 100L)

                    if (rollId != null && index.rolls.any { it.id == rollId }) {
                        addFramesToRoll(rollId, listOf(frame.id))
                    }
                    lastCapturedFrameId = frame.id
                    lastCapturedGalleryUri = null
                    lastCapturedGalleryMime = null

                    // Quick thumbnail for camera corner immediately
                    val thumb = engine.getOrCreateContactThumb(frame, finalEdit)
                    thumbs[frame.id] = thumb
                    lastCapturedThumb = thumb

                    // 3. Develop companion HEIC or JPEG directly from the staged temp DNG before deleting it
                    if (shotCombo.saveCompanion) {
                        val targetFmt = if (shotCombo.preferHeic) ExportFormat.HEIC else ExportFormat.JPEG
                        val res = engine.export(
                            frame = frame,
                            edit = finalEdit,
                            format = targetFmt,
                            includeSidecar = saveSidecar,
                            customStem = stem,
                            preStagedSourceFile = dngNamed,
                        )
                        withContext(Dispatchers.IO) {
                            try {
                                engine.saveToGallery(res.file, res.actualFormat.mime, printDest.relativePath)
                                res.sidecarFile?.let { sc ->
                                    editBackup.writeExportSidecar(sc.name, sc.readText())
                                }
                            } finally {
                                res.file.parentFile?.deleteRecursively()
                            }
                        }
                        if (res.fellBackFromHeic) {
                            showMessage("HEIC encoder unavailable; saved RAW + JPEG instead.")
                        }
                    }
                } finally {
                    dngNamed.delete()
                }
            } catch (e: Exception) {
                Log.e("AppViewModel", "Failed processing captured photo", e)
                showMessage("Capture processing error: ${e.message}")
            } finally {
                tempFile.delete()
                cameraDevelopingCount = (cameraDevelopingCount - 1).coerceAtLeast(0)
            }
        }
    }

    companion object {
        private const val MAX_CACHED_PREVIEWS = 5
    }
}
