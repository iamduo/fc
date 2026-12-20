package studio.filmcomputer.android

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.util.Log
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
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.CaptureCombo
import studio.filmcomputer.android.core.Catalog
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.DarkroomEngine
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.DngSaveDestination
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.ExportFormat
import studio.filmcomputer.android.core.ExportResult
import studio.filmcomputer.android.core.FilmRoll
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
    private val prefs = application.getSharedPreferences("fc_prefs", Context.MODE_PRIVATE)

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

    var statusMessage by mutableStateOf<String?>(null)
    var importProgress by mutableStateOf<String?>(null)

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
    val stripCenters = mutableStateMapOf<Control, Double>()
    var isRendering by mutableStateOf(false)
        private set

    private val undoStacks = mutableMapOf<String, ArrayDeque<Edit>>()
    private val redoStacks = mutableMapOf<String, ArrayDeque<Edit>>()
    var undoVersion by mutableIntStateOf(0)
        private set

    private var renderJob: Job? = null
    private var stripJob: Job? = null

    // Camera mode state
    var cameraEdit by mutableStateOf(Edit(index = 0))
    var cameraAspect by mutableStateOf(CameraAspect.XPAN_65_24)
    var cameraCombo by mutableStateOf(CaptureCombo.RAW_HEIC)
    var cameraPrintDestination by mutableStateOf(PrintSaveDestination.FILM_COMPUTER_DCIM)
    var cameraDngDestination by mutableStateOf(DngSaveDestination.PICTURES_RAW)
    var cameraLiveFx by mutableStateOf(true)
    var cameraSaveSidecar by mutableStateOf(false)
    var cameraShowGrid by mutableStateOf(true)
    var cameraActiveRollId by mutableStateOf<String?>(null)
    var cameraShaderLuts by mutableStateOf<ShaderLuts?>(null)
        private set
    var cameraDevelopingCount by mutableIntStateOf(0)
        private set
    var lastCapturedFrameId by mutableStateOf<String?>(null)
    var lastCapturedThumb by mutableStateOf<Bitmap?>(null)
        private set
    var shutterTrigger by mutableIntStateOf(0)

    init {
        viewModelScope.launch {
            runCatching {
                val cat = materials.ensureReady()
                val loadedFrames = withContext(Dispatchers.IO) { store.loadFrames() }
                val loadedIndex = withContext(Dispatchers.IO) { store.loadIndex(loadedFrames.map { it.id }.toSet()) }
                val loadedVirtual = withContext(Dispatchers.IO) { store.loadVirtualStocks() }

                catalog = cat
                frames = loadedFrames
                index = loadedIndex
                virtualStocks = loadedVirtual

                // Restore camera preferences
                val savedStockIdx = prefs.getInt("cam_stock", 0).coerceIn(0, cat.stocks.lastIndex.coerceAtLeast(0))
                val savedAspect = runCatching { CameraAspect.valueOf(prefs.getString("cam_aspect", CameraAspect.XPAN_65_24.name)!!) }
                    .getOrDefault(CameraAspect.XPAN_65_24)
                val savedCombo = runCatching { CaptureCombo.valueOf(prefs.getString("cam_combo", CaptureCombo.RAW_HEIC.name)!!) }
                    .getOrDefault(CaptureCombo.RAW_HEIC)
                val savedPrintDest = runCatching { PrintSaveDestination.valueOf(prefs.getString("cam_print_dest", PrintSaveDestination.FILM_COMPUTER_DCIM.name)!!) }
                    .getOrDefault(PrintSaveDestination.FILM_COMPUTER_DCIM)
                val savedDngDest = runCatching { DngSaveDestination.valueOf(prefs.getString("cam_dng_dest", DngSaveDestination.PICTURES_RAW.name)!!) }
                    .getOrDefault(DngSaveDestination.PICTURES_RAW)
                cameraEdit = Edit(index = savedStockIdx)
                cameraAspect = savedAspect
                cameraCombo = savedCombo
                cameraPrintDestination = savedPrintDest
                cameraDngDestination = savedDngDest
                cameraLiveFx = prefs.getBoolean("cam_live_fx", true)
                cameraSaveSidecar = prefs.getBoolean("cam_sidecar", false)
                cameraShowGrid = prefs.getBoolean("cam_grid", true)
                isReady = true
                refreshCameraShaderLuts()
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
            val cat = catalog
            val defaultIdx = if (roll != null && cat != null) cat.indexOfStock(roll.stockId) else 0
            store.loadEdit(frame.id, defaultIndex = defaultIdx, initialCrop = frame.initialCrop)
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

    fun updateEdit(frame: Frame, recordUndo: Boolean = true, transform: (Edit) -> Edit) {
        val old = editFor(frame)
        val updated = transform(old)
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
        thumbs.remove(frame.id)

        val r = route
        if (r is Route.Develop && r.frameId == frame.id) {
            scheduleDevelopRender(frame, updated)
        }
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
        thumbs.remove(frame.id)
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
        thumbs.remove(frame.id)
        scheduleDevelopRender(frame, next)
    }

    fun openDevelop(frameId: String, scopeIds: List<String>? = null) {
        val frame = frameById(frameId) ?: return
        val scope = scopeIds ?: frames.map { it.id }
        val edit = editFor(frame)
        val stock = catalog?.stocks?.getOrNull(edit.index)
        if (activeAxis == Control.PAPER && stock?.paper != true) activeAxis = Control.EXPOSURE
        stripCenters.clear()
        // Remember recent in roll
        index.rollFor(frameId)?.let { roll ->
            val newRecent = (listOf(frameId) + roll.recent.filter { it != frameId }).take(16)
            saveIndex(index.copy(rolls = index.rolls.map { if (it.id == roll.id) it.copy(recent = newRecent) else it }))
        }
        route = Route.Develop(frameId, scope)
        scheduleDevelopRender(frame, edit)
    }

    fun openCamera(fromEdit: Edit? = null) {
        if (fromEdit != null) {
            cameraEdit = fromEdit.copy(manual = emptyMap(), pins = emptySet(), frozen = null, subject = null)
            refreshCameraShaderLuts()
        }
        route = Route.Camera
    }

    fun scheduleDevelopRender(frame: Frame, edit: Edit, delayMs: Long = 0L) {
        renderJob?.cancel()
        renderJob = viewModelScope.launch {
            if (delayMs > 0) delay(delayMs)
            isRendering = true
            try {
                val decision = engine.resolveDecision(frame, edit)
                activeDecision = decision
                val bmp = engine.renderPreview(frame, edit, decision, maxEdge = 1440, applyCrop = true)
                if (bmp != null) activePreview = bmp
                scheduleStripRender(frame, edit, decision)
            } catch (e: Exception) {
                if (e !is kotlinx.coroutines.CancellationException) {
                    Log.e("AppViewModel", "Render error", e)
                    showMessage(e.message ?: "Render failed.")
                }
            } finally {
                isRendering = false
            }
        }
    }

    fun scheduleStripRender(frame: Frame, edit: Edit, decision: Decision = activeDecision) {
        stripJob?.cancel()
        val axis = activeAxis
        val value = edit.offset(axis)
        val center = axis.alignCenter(stripCenters[axis], value)
        stripCenters[axis] = center
        val stops = axis.stops(center, value)

        stripJob = viewModelScope.launch {
            delay(40)
            val results = stops.map { stop ->
                val trial = edit.copy(manual = edit.manual + (axis to stop))
                val bmp = engine.renderThumbnail(frame, trial, decision, maxEdge = 240)
                stop to bmp
            }
            stripBitmaps = results
        }
    }

    fun renderCompareTarget(frame: Frame, edit: Edit, neutral: Boolean) {
        viewModelScope.launch {
            val cat = catalog ?: return@launch
            compareBitmap = if (neutral) {
                val neutralIdx = cat.indexOfStock("neutral")
                val neutralEdit = edit.copy(index = neutralIdx, assisted = false, lensFilter = null, filter81c = false, virtual = null)
                engine.renderPreview(frame, neutralEdit, Decision(), maxEdge = 1080, applyCrop = true)
            } else {
                val rawEdit = edit.copy(assisted = false)
                engine.renderPreview(frame, rawEdit, Decision(), maxEdge = 1080, applyCrop = true)
            }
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

    private fun saveIndex(newIndex: LibraryIndex) {
        index = newIndex
        viewModelScope.launch(Dispatchers.IO) { store.saveIndex(newIndex) }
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
                    it.copy(index = stockIdx, individualStock = false, virtual = null, paper = null, frozen = null)
                }
            }
        }
    }

    fun deleteFrames(frameIds: Collection<String>) {
        val set = frameIds.toSet()
        frames = frames.filter { it.id !in set }
        set.forEach { id ->
            edits.remove(id)
            thumbs.remove(id)
            undoStacks.remove(id)
            redoStacks.remove(id)
        }
        val updatedRolls = index.rolls.mapNotNull { r ->
            val rem = r.frames.filter { it !in set }
            if (rem.isEmpty()) null else r.copy(frames = rem, recent = r.recent.filter { it !in set })
        }
        saveIndex(LibraryIndex(updatedRolls, index.picks - set))
        viewModelScope.launch(Dispatchers.IO) { set.forEach { store.deleteFrame(it) } }
        val r = route
        if (r is Route.Develop && r.frameId in set) route = Route.Library
    }

    fun importUris(uris: List<Uri>, targetRollId: String? = null, openIfSingle: Boolean = true) {
        if (uris.isEmpty()) return
        viewModelScope.launch {
            var ok = 0
            var fail = 0
            val imported = mutableListOf<Frame>()
            for ((i, uri) in uris.withIndex()) {
                importProgress = "Importing ${i + 1} / ${uris.size}…"
                runCatching { engine.importUri(uri) }
                    .onSuccess { (frame, isNew) ->
                        ok++
                        imported += frame
                        if (isNew) {
                            frames = listOf(frame) + frames.filter { it.id != frame.id }
                            if (targetRollId != null) {
                                val roll = index.rolls.firstOrNull { it.id == targetRollId }
                                val stockIdx = if (roll != null && catalog != null) catalog!!.indexOfStock(roll.stockId) else 0
                                val e = Edit(index = stockIdx, crop = frame.initialCrop)
                                edits[frame.id] = e
                                withContext(Dispatchers.IO) { store.saveEdit(frame.id, e) }
                            }
                        }
                    }
                    .onFailure {
                        fail++
                        Log.w("AppViewModel", "Import failed for $uri", it)
                    }
            }
            importProgress = null
            if (targetRollId != null && imported.isNotEmpty()) {
                addFramesToRoll(targetRollId, imported.map { it.id })
            }
            if (fail > 0) showMessage("Imported $ok photograph(s); $fail failed.")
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
                val replayed = RecipeCodec.decodeAndReplay(text, frame, cat)
                updateEdit(frame) { replayed }
                showMessage("Recipe loaded (${replayed.stockName(cat)}).")
            }.onFailure { e ->
                showMessage(e.message ?: "Could not load recipe.")
            }
        }
    }

    fun saveVirtualStock(stock: VirtualStock) {
        virtualStocks = virtualStocks.filter { it.fingerprint != stock.fingerprint } + stock
        viewModelScope.launch(Dispatchers.IO) { store.saveVirtualStocks(virtualStocks) }
    }

    fun deleteVirtualStock(stock: VirtualStock) {
        virtualStocks = virtualStocks.filter { it.fingerprint != stock.fingerprint }
        viewModelScope.launch(Dispatchers.IO) { store.saveVirtualStocks(virtualStocks) }
    }

    suspend fun exportFrame(frame: Frame, format: ExportFormat, sidecar: Boolean): Result<ExportResult> {
        return runCatching { engine.export(frame, editFor(frame), format, sidecar) }
    }

    // ---- Camera Mode ----

    fun updateCameraEdit(transform: (Edit) -> Edit) {
        cameraEdit = transform(cameraEdit)
        prefs.edit().putInt("cam_stock", cameraEdit.index).apply()
        refreshCameraShaderLuts()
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
        prefs.edit().putString("cam_print_dest", dest.name).apply()
    }

    fun setCameraDngDest(dest: DngSaveDestination) {
        cameraDngDestination = dest
        prefs.edit().putString("cam_dng_dest", dest.name).apply()
    }

    fun setCameraLiveFxEnabled(enabled: Boolean) {
        cameraLiveFx = enabled
        prefs.edit().putBoolean("cam_live_fx", enabled).apply()
    }

    fun exportOriginalDng(frame: Frame, destFolder: String = "Pictures/Film Computer RAW") {
        viewModelScope.launch {
            val file = store.frameFile(frame)
            val tmp = withContext(Dispatchers.IO) {
                val out = File(getApplication<Application>().cacheDir, "${frame.name}.${frame.extension}")
                file.copyTo(out, overwrite = true)
                out
            }
            val uri = withContext(Dispatchers.IO) {
                engine.saveToGallery(tmp, "image/x-adobe-dng", destFolder).also { tmp.delete() }
            }
            if (uri != null) showMessage("Saved ${frame.name}.${frame.extension} to $destFolder.")
            else showMessage("Could not save original DNG.")
        }
    }

    fun syncLibraryRawsToExternal() {
        val cat = catalog ?: return
        val rawFrames = frames.filter { it.isRaw(cat) }
        if (rawFrames.isEmpty()) {
            showMessage("No RAW frames in Library to export.")
            return
        }
        viewModelScope.launch {
            val destFolder = "Pictures/Film Computer RAW"
            val existing = withContext(Dispatchers.IO) { engine.listGalleryNames(destFolder) }
            var copied = 0
            var skipped = 0
            for (frame in rawFrames) {
                val targetName = "${frame.name}.${frame.extension}"
                if (targetName in existing) {
                    skipped++
                    continue
                }
                val file = store.frameFile(frame)
                val ok = withContext(Dispatchers.IO) {
                    val tmp = File(getApplication<Application>().cacheDir, targetName)
                    file.copyTo(tmp, overwrite = true)
                    val uri = engine.saveToGallery(tmp, "image/x-adobe-dng", destFolder)
                    tmp.delete()
                    uri != null
                }
                if (ok) copied++
            }
            showMessage(
                when {
                    copied > 0 && skipped > 0 -> "Saved $copied DNG(s) to $destFolder ($skipped already there)."
                    copied > 0 -> "Saved $copied DNG(s) to $destFolder."
                    else -> "All $skipped Library DNG(s) are already in $destFolder."
                }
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
            cameraShaderLuts = runCatching { engine.extractShaderLuts(cameraEdit) }.getOrNull()
        }
    }

    // Called by SpectralCameraController when a RAW DNG has been written to tempDng.
    fun onCameraRawCaptured(
        tempDng: File,
        shotEdit: Edit,
        shotAspect: CameraAspect,
        shotCombo: CaptureCombo,
        printDest: PrintSaveDestination,
        dngDest: DngSaveDestination,
        saveSidecar: Boolean,
        rollId: String?,
        isLandscapeCapture: Boolean,
    ) {
        cameraDevelopingCount++
        viewModelScope.launch {
            try {
                val cat = catalog ?: return@launch
                val stock = cat.stocks.getOrElse(shotEdit.index) { cat.stocks.first() }
                val ts = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                val aspectTag = "${shotAspect.w}x${shotAspect.h}"
                val stem = "FC_${ts}_${aspectTag}_${stock.id}"

                val dngNamed = File(tempDng.parentFile, "$stem.dng")
                tempDng.renameTo(dngNamed)

                // 1. Save uncropped DNG to MediaStore only if requested (default LIBRARY_ONLY prevents Google Photos double backups!)
                when (dngDest) {
                    DngSaveDestination.LIBRARY_ONLY -> Unit
                    DngSaveDestination.PICTURES_RAW -> withContext(Dispatchers.IO) {
                        engine.saveToGallery(dngNamed, "image/x-adobe-dng", "Pictures/Film Computer RAW")
                    }
                    DngSaveDestination.DCIM -> withContext(Dispatchers.IO) {
                        engine.saveToGallery(dngNamed, "image/x-adobe-dng", "DCIM/Film Computer")
                    }
                }

                // 2. Import uncropped DNG into Film Computer library
                val (frame, _) = engine.importLocalFile(dngNamed, stem, "dng", initialCropOverride = null)
                dngNamed.delete()

                // Match the viewfinder mask: 65:24 is always a wide horizontal panoramic strip;
                // other ratios (4:3, 3:2, 16:9) follow the captured frame orientation.
                val targetRatio = when {
                    shotAspect == CameraAspect.XPAN_65_24 -> shotAspect.ratio
                    frame.width >= frame.height -> shotAspect.ratio
                    else -> 1.0 / shotAspect.ratio
                }
                val cropRect = Framing.cropForAspect(frame.width, frame.height, targetRatio)
                val finalEdit = shotEdit.copy(crop = cropRect)

                frames = listOf(frame) + frames.filter { it.id != frame.id }
                edits[frame.id] = finalEdit
                withContext(Dispatchers.IO) { store.saveEdit(frame.id, finalEdit) }

                if (rollId != null && index.rolls.any { it.id == rollId }) {
                    addFramesToRoll(rollId, listOf(frame.id))
                }
                lastCapturedFrameId = frame.id

                // Quick thumbnail for camera corner immediately
                val thumb = engine.getOrCreateContactThumb(frame, finalEdit)
                thumbs[frame.id] = thumb
                lastCapturedThumb = thumb

                // 3. Develop companion HEIC or JPEG through the exact native spectral simulation
                if (shotCombo.saveCompanion) {
                    val targetFmt = if (shotCombo.preferHeic) ExportFormat.HEIC else ExportFormat.JPEG
                    val res = engine.export(frame, finalEdit, targetFmt, saveSidecar, customStem = stem)
                    withContext(Dispatchers.IO) {
                        engine.saveToGallery(res.file, res.actualFormat.mime, printDest.relativePath)
                        res.sidecarFile?.let { sc ->
                            engine.saveToGallery(sc, "application/json", "Download/Film Computer")
                        }
                    }
                    if (res.fellBackFromHeic) {
                        showMessage("HEIC encoder unavailable; saved RAW + JPEG instead.")
                    }
                }
            } catch (e: Exception) {
                Log.e("AppViewModel", "Failed processing captured RAW", e)
                showMessage("Capture processing error: ${e.message}")
                tempDng.delete()
            } finally {
                cameraDevelopingCount = (cameraDevelopingCount - 1).coerceAtLeast(0)
            }
        }
    }
}
