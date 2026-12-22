package studio.filmcomputer.android.core

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.FaceDetector
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.content.FileProvider
import androidx.exifinterface.media.ExifInterface
import androidx.heifwriter.HeifWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class WorkingNegative(
    val raster: NativeRaster,
    val nativeWidth: Int,
    val nativeHeight: Int,
    val anchor: Double,
    val sceneWB: DoubleArray?,
)

data class ExportResult(
    val file: File,
    val actualFormat: ExportFormat,
    val sidecarFile: File?,
    val fellBackFromHeic: Boolean = false,
    val bitDepth: Int = 8,
)

data class EphemeralExportResult(
    val file: File,
    val actualFormat: ExportFormat,
    val sidecarFile: File?,
    val thumbnail: Bitmap?,
    val fellBackFromHeic: Boolean = false,
    val bitDepth: Int = 8,
)

data class StockLabVariation(
    val value: Double,
    val bitmap: Bitmap?,
    val profile: StockProfile?,
)

class DarkroomEngine(
    private val context: Context,
    val materials: MaterialsManager,
    val store: LibraryStore,
) {
    private val tag = "DarkroomEngine"
    private val workingCacheDir = File(context.cacheDir, "WorkingNegative-v1").apply { mkdirs() }
    private val thumbCacheDir = File(context.cacheDir, "Thumbs-v1").apply { mkdirs() }
    private val exportCacheDir = File(context.cacheDir, "exports").apply { mkdirs() }

    private data class StockKey(val stockId: String, val paper: String?, val oneLight: Boolean)
    private data class WorkingKey(val frameId: String, val daylightGate: Boolean)

    private val engineMutex = Mutex()
    private val baseStocks = LinkedHashMap<StockKey, Long>(16, 0.75f, true)
    private val workingCache = LinkedHashMap<WorkingKey, WorkingNegative>(4, 0.75f, true)
    private val facesCache = ConcurrentHashMap<String, DoubleArray>()

    val catalog: Catalog get() = checkNotNull(materials.catalog) { "Materials not loaded yet." }

    private fun versionHash(): Long {
        var h = -3750763034362895579L // 14695981039346656037 unsigned
        for (b in catalog.inputVersion.toByteArray(Charsets.UTF_8)) {
            h = h xor (b.toLong() and 0xFFL)
            h *= 1099511628211L
        }
        return h
    }

    private fun getOrLoadBaseStockLocked(stock: Stock, paper: String?, oneLight: Boolean): Long {
        val validPaper = if (stock.paper && paper != null && catalog.paperModels.containsKey(paper)) paper else null
        val ol = oneLight && stock.hasOneLightEnlarger
        val key = StockKey(stock.id, validPaper, ol)
        baseStocks[key]?.let { return it }
        val file = materials.stockFile(stock, validPaper)
        val ptr = NativeEngine.nativeLoadStock(file.absolutePath, if (ol) 1 else 0)
        if (ptr == 0L) throw IllegalStateException("Could not load stock ${stock.name} (${file.name}).")
        baseStocks[key] = ptr
        // Evict oldest if too many base stocks loaded
        while (baseStocks.size > 6) {
            val eldest = baseStocks.entries.first()
            if (eldest.key == key) break
            NativeEngine.nativeCloseStock(eldest.value)
            baseStocks.remove(eldest.key)
        }
        return ptr
    }

    private fun <T> withStockLocked(
        stock: Stock,
        edit: Edit,
        sceneWB: DoubleArray?,
        block: (Long) -> T,
    ): T {
        val validPaper = if (stock.paper && edit.paper != null && catalog.paperModels.containsKey(edit.paper)) edit.paper else null
        val basePtr = getOrLoadBaseStockLocked(stock, validPaper, edit.oneLight)
        val virtual = edit.virtual
        if (virtual != null && virtual.validFor(stock, catalog)) {
            val file = materials.stockFile(stock, validPaper)
            val profile = DoubleArray(777)
            val draftPtr = NativeEngine.nativeCreateDraftFrom(basePtr, file.absolutePath, virtual.controlsArray, profile)
            if (draftPtr != 0L) {
                return try {
                    block(draftPtr)
                } finally {
                    NativeEngine.nativeCloseStock(draftPtr)
                }
            }
        }
        if (!edit.oneLight && stock.usesLabTiming && sceneWB != null && sceneWB.size == 3 && sceneWB.all { it.isFinite() }) {
            val timedPtr = NativeEngine.nativeLoadStockTimedFrom(basePtr, sceneWB)
            if (timedPtr != 0L) {
                return try {
                    block(timedPtr)
                } finally {
                    NativeEngine.nativeCloseStock(timedPtr)
                }
            }
        }
        return block(basePtr)
    }

    suspend fun extractShaderLuts(edit: Edit): ShaderLuts? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        engineMutex.withLock {
            withStockLocked(stock, edit, null) { ptr ->
                val filmEv = edit.offset(Control.EXPOSURE)
                val printEv = if (stock.paper) edit.offset(Control.PAPER) else 0.0
                val warmth = edit.offset(Control.WARMTH)
                val tint = edit.offset(Control.TINT)
                val filterIdx = if (stock.id != "neutral" && edit.lens != null) {
                    catalog.lenses.indexOf(edit.lens).let { if (it >= 0) it + 1 else 0 }
                } else 0
                NativeEngine.extractShaderLuts(ptr, filmEv, printEv, warmth, tint, filterIdx)
            }
        }
    }

    suspend fun importUri(uri: Uri): Pair<Frame, Boolean> = withContext(Dispatchers.IO) {
        val cr = context.contentResolver
        var displayName = "photo"
        var ext = "jpg"
        cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val n = c.getString(0)
                if (!n.isNullOrBlank()) {
                    displayName = n.substringBeforeLast('.')
                    val e = n.substringAfterLast('.', "").lowercase(Locale.US)
                    if (e.isNotBlank()) ext = e
                }
            }
        }
        val tmp = File(context.cacheDir, "import_${System.nanoTime()}.$ext")
        try {
            cr.openInputStream(uri)?.use { input ->
                FileOutputStream(tmp).use { output -> input.copyTo(output, 256 * 1024) }
            } ?: throw IllegalStateException("Could not open selected file.")
            importLocalFile(tmp, displayName, ext, initialCropOverride = null)
        } finally {
            tmp.delete()
        }
    }

    suspend fun importLocalFile(
        sourceFile: File,
        displayName: String,
        ext: String,
        initialCropOverride: List<Double>? = null,
    ): Pair<Frame, Boolean> = withContext(Dispatchers.IO) {
        val id = store.sha256File(sourceFile)
        val existingMeta = File(store.frameDir(id), "frame.json")
        if (existingMeta.exists()) {
            val existing = store.loadFrames().firstOrNull { it.id == id }
            if (existing != null) return@withContext existing to false
        }

        val cleanExt = ext.lowercase(Locale.US).ifBlank { "dng" }
        val fileName = "original.$cleanExt"
        val dir = store.frameDir(id).apply { mkdirs() }
        val dest = File(dir, fileName)
        sourceFile.copyTo(dest, overwrite = true)

        val isRaw = cleanExt in catalog.raw
        var width = 0
        var height = 0
        var anchor = 0.0
        var cameraCrop: List<Double>? = initialCropOverride

        if (isRaw) {
            val meta = DoubleArray(6)
            val wb = DoubleArray(3)
            val handle = NativeEngine.nativeDecodeRaw(dest.absolutePath, 1440, 0, meta, wb)
            if (handle == 0L) {
                dir.deleteRecursively()
                throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
            }
            val w = meta[1].toInt()
            val h = meta[2].toInt()
            width = meta[3].toInt()
            height = meta[4].toInt()
            anchor = meta[5]
            val raster = NativeRaster(handle, w, h)
            val validWb = if (wb.all { it.isFinite() }) wb else null
            saveWorkingToDisk(id, false, raster, width, height, anchor, dest.length(), validWb)
            raster.close()
            if (cameraCrop == null) {
                val framing = NativeEngine.nativeReadRawFraming(dest.absolutePath)
                cameraCrop = Framing.cameraCrop(framing)
            }
        } else if (cleanExt == "tif" || cleanExt == "tiff") {
            val dims = IntArray(2)
            val handle = NativeEngine.nativeDecodeTiff(dest.absolutePath, dims)
            if (handle == 0L) {
                dir.deleteRecursively()
                throw IllegalStateException("Unsupported TIFF file.")
            }
            width = dims[0]
            height = dims[1]
            val full = NativeRaster(handle, width, height)
            val working = downscaleIfNeeded(full, 1440)
            saveWorkingToDisk(id, false, working, width, height, 0.0, dest.length(), null)
            if (working !== full) working.close()
            full.close()
        } else {
            val bmp = decodeOrientedBitmap(dest, maxEdge = 0)
                ?: run {
                    dir.deleteRecursively()
                    throw IllegalStateException("Could not decode image.")
                }
            width = bmp.width
            height = bmp.height
            val fullHandle = NativeEngine.nativeCreateRasterFromBitmap(bmp)
            bmp.recycle()
            if (fullHandle == 0L) {
                dir.deleteRecursively()
                throw IllegalStateException("Could not prepare image raster.")
            }
            val full = NativeRaster(fullHandle, width, height)
            val working = downscaleIfNeeded(full, 1440)
            saveWorkingToDisk(id, false, working, width, height, 0.0, dest.length(), null)
            if (working !== full) working.close()
            full.close()
        }

        val frame = Frame(
            id = id,
            name = displayName.ifBlank { "Frame" },
            file = fileName,
            width = width,
            height = height,
            anchor = anchor,
            createdMs = System.currentTimeMillis(),
            initialCrop = cameraCrop,
        )
        store.saveFrame(frame)
        frame to true
    }

    private fun downscaleIfNeeded(src: NativeRaster, maxEdge: Int): NativeRaster {
        val edge = max(src.width, src.height)
        if (edge <= maxEdge) return src
        val ratio = maxEdge.toDouble() / edge
        val dw = max(1, (src.width * ratio).roundToInt())
        val dh = max(1, (src.height * ratio).roundToInt())
        val h = NativeEngine.nativeScaleRaster(src.handle, dw, dh)
        return if (h != 0L) NativeRaster(h, dw, dh) else src
    }

    private fun workingDiskFile(frameId: String, daylightGate: Boolean): File =
        File(workingCacheDir, "$frameId-${if (daylightGate) "dg" else "std"}.fcr")

    private fun saveWorkingToDisk(
        frameId: String,
        daylightGate: Boolean,
        raster: NativeRaster,
        nw: Int,
        nh: Int,
        anchor: Double,
        sourceSize: Long,
        wb: DoubleArray?,
    ) {
        val f = workingDiskFile(frameId, daylightGate)
        NativeEngine.nativeSaveWorkingRaster(
            f.absolutePath,
            raster.handle,
            versionHash(),
            nw,
            nh,
            anchor,
            sourceSize,
            wb?.getOrNull(0) ?: Double.NaN,
            wb?.getOrNull(1) ?: Double.NaN,
            wb?.getOrNull(2) ?: Double.NaN,
        )
    }

    private fun needsDaylightGate(frame: Frame, edit: Edit): Boolean {
        if (!frame.isRaw(catalog)) return false
        val stock = catalog.stocks.getOrNull(edit.index) ?: return false
        return edit.oneLight || stock.usesLabTiming
    }

    suspend fun getWorking(frame: Frame, daylightGate: Boolean): WorkingNegative = withContext(Dispatchers.IO) {
        val key = WorkingKey(frame.id, daylightGate)
        synchronized(workingCache) {
            workingCache[key]?.let { if (!it.raster.isClosed) return@withContext it }
        }
        val file = store.frameFile(frame)
        val sourceSize = file.length()

        // Try disk cache first
        val disk = workingDiskFile(frame.id, daylightGate)
        if (disk.exists()) {
            val meta = DoubleArray(8)
            val handle = NativeEngine.nativeLoadWorkingRaster(disk.absolutePath, versionHash(), sourceSize, meta)
            if (handle != 0L) {
                val wb = doubleArrayOf(meta[5], meta[6], meta[7])
                val wn = WorkingNegative(
                    raster = NativeRaster(handle, meta[0].toInt(), meta[1].toInt()),
                    nativeWidth = meta[2].toInt(),
                    nativeHeight = meta[3].toInt(),
                    anchor = meta[4],
                    sceneWB = if (wb.all { it.isFinite() }) wb else null,
                )
                cacheWorking(key, wn)
                return@withContext wn
            }
        }

        // Decode fresh
        val ext = frame.extension
        val wn: WorkingNegative = when {
            frame.isRaw(catalog) -> {
                val meta = DoubleArray(6)
                val wb = DoubleArray(3)
                val handle = NativeEngine.nativeDecodeRaw(file.absolutePath, 1440, if (daylightGate) 1 else 0, meta, wb)
                if (handle == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
                val rawRaster = NativeRaster(handle, meta[1].toInt(), meta[2].toInt())
                val working = downscaleIfNeeded(rawRaster, 1440)
                if (working !== rawRaster) rawRaster.close()
                WorkingNegative(
                    raster = working,
                    nativeWidth = meta[3].toInt(),
                    nativeHeight = meta[4].toInt(),
                    anchor = meta[5],
                    sceneWB = if (wb.all { it.isFinite() }) wb else null,
                )
            }
            ext == "tif" || ext == "tiff" -> {
                val dims = IntArray(2)
                val handle = NativeEngine.nativeDecodeTiff(file.absolutePath, dims)
                if (handle == 0L) throw IllegalStateException("Unsupported TIFF.")
                val full = NativeRaster(handle, dims[0], dims[1])
                val working = downscaleIfNeeded(full, 1440)
                if (working !== full) full.close()
                WorkingNegative(working, dims[0], dims[1], 0.0, null)
            }
            else -> {
                val bmp = decodeOrientedBitmap(file, maxEdge = 1440)
                    ?: throw IllegalStateException("Could not decode image.")
                val h = NativeEngine.nativeCreateRasterFromBitmap(bmp)
                val w = bmp.width
                val ht = bmp.height
                bmp.recycle()
                if (h == 0L) throw IllegalStateException("Could not create raster.")
                val r = NativeRaster(h, w, ht)
                WorkingNegative(r, frame.width, frame.height, 0.0, null)
            }
        }
        saveWorkingToDisk(frame.id, daylightGate, wn.raster, wn.nativeWidth, wn.nativeHeight, wn.anchor, sourceSize, wn.sceneWB)
        cacheWorking(key, wn)
        wn
    }

    private fun cacheWorking(key: WorkingKey, wn: WorkingNegative) {
        synchronized(workingCache) {
            workingCache[key] = wn
            while (workingCache.size > 3) {
                val eldest = workingCache.entries.first()
                if (eldest.key == key) break
                eldest.value.raster.close()
                workingCache.remove(eldest.key)
            }
        }
    }

    private fun detectFaces(frameId: String?, raster: NativeRaster): DoubleArray {
        if (frameId != null) {
            facesCache[frameId]?.let { return it }
        }
        val maxEdge = 512
        val scale = min(1.0, maxEdge.toDouble() / max(raster.width, raster.height))
        val sw = max(2, ((raster.width * scale).roundToInt()) and 0x7FFFFFFE) // even width required by FaceDetector
        val sh = max(2, (raster.height * scale).roundToInt())
        val smallHandle = if (sw != raster.width || sh != raster.height) {
            NativeEngine.nativeScaleRaster(raster.handle, sw, sh)
        } else raster.handle
        if (smallHandle == 0L) return DoubleArray(0)
        try {
            val rgb = NativeEngine.nativeEncodeFaceInput(smallHandle) ?: return DoubleArray(0)
            val bmp = Bitmap.createBitmap(sw, sh, Bitmap.Config.RGB_565)
            val pixels = IntArray(sw * sh)
            for (i in pixels.indices) {
                val r = rgb[3 * i].toInt() and 0xFF
                val g = rgb[3 * i + 1].toInt() and 0xFF
                val b = rgb[3 * i + 2].toInt() and 0xFF
                pixels[i] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            }
            bmp.setPixels(pixels, 0, sw, 0, 0, sw, sh)
            val detector = FaceDetector(sw, sh, 8)
            val found = arrayOfNulls<FaceDetector.Face>(8)
            val count = detector.findFaces(bmp, found)
            bmp.recycle()
            val boxes = mutableListOf<Double>()
            val mid = android.graphics.PointF()
            for (i in 0 until count) {
                val face = found[i] ?: continue
                if (face.confidence() < 0.35f) continue
                face.getMidPoint(mid)
                val eyes = face.eyesDistance()
                if (eyes <= 2f) continue
                val bw = (eyes * 2.4f) / sw
                val bh = (eyes * 2.8f) / sh
                val bx = (mid.x / sw - bw * 0.5).coerceIn(0.0, 1.0)
                val by = (mid.y / sh - bh * 0.42).coerceIn(0.0, 1.0)
                boxes.add(bx)
                boxes.add(by)
                boxes.add(min(bw.toDouble(), 1.0 - bx))
                boxes.add(min(bh.toDouble(), 1.0 - by))
                boxes.add(face.confidence().toDouble().coerceIn(0.0, 1.0))
            }
            val arr = boxes.toDoubleArray()
            if (frameId != null) {
                facesCache[frameId] = arr
            }
            return arr
        } finally {
            if (smallHandle != raster.handle) NativeEngine.nativeReleaseRaster(smallHandle)
        }
    }

    private suspend fun meterRaster(
        raster: NativeRaster,
        isRaw: Boolean,
        stock: Stock,
        edit: Edit,
        sceneWB: DoubleArray?,
        cacheFrameId: String?,
    ): Decision {
        if (raster.isClosed) return Decision()
        val boxes: DoubleArray
        val count: Int
        val subject = edit.subject
        if (subject != null && subject.size == 4) {
            boxes = subject.toDoubleArray()
            count = -1
        } else {
            val detected = detectFaces(cacheFrameId, raster)
            boxes = detected
            count = detected.size / 5
        }

        val locks = Control.entries.foldIndexed(0) { idx, acc, c ->
            if (c in edit.pins) acc or (1 shl idx) else acc
        }
        val manual = DoubleArray(4) { i -> edit.offset(Control.entries[i]) }
        val limited = if (isRaw) 0 else 1
        val outResult = DoubleArray(8)

        return engineMutex.withLock {
            if (raster.isClosed) return@withLock Decision()
            val scenePtr = NativeEngine.nativeCreateScene(raster.handle, if (boxes.isEmpty()) null else boxes, count)
            if (scenePtr == 0L) return@withLock Decision(reason = "Could not analyze scene.")
            try {
                withStockLocked(stock, edit, sceneWB) { stockPtr ->
                    val reason = NativeEngine.nativeMeterScene(
                        stockPtr, scenePtr, edit.intent.wire, locks, manual, limited, outResult
                    )
                    if (reason == null) Decision(reason = "Metering unavailable.")
                    else {
                        val delta = mapOf(
                            Control.EXPOSURE.id to outResult[0],
                            Control.PAPER.id to outResult[1],
                            Control.WARMTH.id to outResult[2],
                            Control.TINT.id to outResult[3],
                        )
                        val src = when (outResult[6].toInt()) {
                            1 -> "user"
                            2 -> "faces"
                            else -> "scene"
                        }
                        val status = if (outResult[7].toInt() == 0) "applied" else "guarded"
                        Decision(delta, reason, status, src, outResult[4], outResult[5])
                    }
                }
            } finally {
                NativeEngine.nativeCloseScene(scenePtr)
            }
        }
    }

    suspend fun resolveDecision(frame: Frame, edit: Edit): Decision = withContext(Dispatchers.Default) {
        edit.frozen?.let { return@withContext it }
        if (!edit.assisted) return@withContext Decision()
        val stock = catalog.stocks.getOrElse(edit.index) { return@withContext Decision() }
        if (stock.id == "neutral") return@withContext Decision(reason = "Neutral baseline.")

        val dg = needsDaylightGate(frame, edit)
        val wn = getWorking(frame, dg)
        meterRaster(wn.raster, frame.isRaw(catalog), stock, edit, wn.sceneWB, cacheFrameId = frame.id)
    }

    private fun buildControls(
        stock: Stock,
        stockPtr: Long,
        edit: Edit,
        decision: Decision?,
        width: Int,
        height: Int,
        sourceEdge: Int,
    ): Pair<DoubleArray, Int> {
        val f = edit.finish
        val areaScale = edit.areaScale(stock)
        var grain = f.grain
        if (areaScale > 0 && grain > 0 && sourceEdge > max(width, height)) {
            val gain = NativeEngine.nativePreviewGain(stockPtr, f.gateMm, sourceEdge, max(width, height))
            grain = min(2.0, grain * gain)
        }
        val controls = doubleArrayOf(
            edit.total(Control.EXPOSURE, decision),
            if (stock.paper) edit.total(Control.PAPER, decision) else 0.0,
            edit.total(Control.WARMTH, decision),
            edit.total(Control.TINT, decision),
            grain,
            f.halation,
            f.diffusion,
            f.gateMm,
            areaScale,
        )
        val filter = if (stock.id != "neutral" && edit.lens != null) {
            catalog.lenses.indexOf(edit.lens).let { if (it >= 0) it + 1 else 0 }
        } else 0
        return controls to filter
    }

    suspend fun renderPreview(
        frame: Frame,
        edit: Edit,
        decision: Decision?,
        maxEdge: Int = 1440,
        applyCrop: Boolean = true,
    ): Bitmap? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val dg = needsDaylightGate(frame, edit)
        val wn = getWorking(frame, dg)
        if (wn.raster.isClosed) return@withContext null

        val sourceEdge = max(wn.nativeWidth, wn.nativeHeight)
        val useRaster = if (maxEdge < max(wn.raster.width, wn.raster.height)) {
            downscaleIfNeeded(wn.raster, maxEdge)
        } else wn.raster

        try {
            val crop = if (applyCrop) Framing.pixels(edit.crop, useRaster.width, useRaster.height)
            else PixelRect(0, 0, useRaster.width, useRaster.height)
            val outBmp = Bitmap.createBitmap(crop.w, crop.h, Bitmap.Config.ARGB_8888)
            val ok = engineMutex.withLock {
                if (useRaster.isClosed) false
                else withStockLocked(stock, edit, wn.sceneWB) { stockPtr ->
                    val (controls, filter) = buildControls(stock, stockPtr, edit, decision, useRaster.width, useRaster.height, sourceEdge)
                    NativeEngine.nativeRenderToBitmap(
                        stockPtr, useRaster.handle, controls, edit.finish.seed.toInt(), filter,
                        crop.x, crop.y, crop.w, crop.h, outBmp,
                    )
                }
            }
            if (ok) outBmp else { outBmp.recycle(); null }
        } finally {
            if (useRaster !== wn.raster) useRaster.close()
        }
    }

    // Fast tile rendering for 5-up strip, stock contact sheet, or Stock Lab
    suspend fun renderThumbnail(frame: Frame, edit: Edit, decision: Decision? = null, maxEdge: Int = 420): Bitmap? {
        return runCatching { renderPreview(frame, edit, decision, maxEdge = maxEdge, applyCrop = true) }.getOrNull()
    }

    suspend fun getOrCreateContactThumb(frame: Frame, edit: Edit): Bitmap? = withContext(Dispatchers.IO) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val key = sha256Hex("${frame.id}|${stock.id}|${edit.paper}|${edit.lens?.code}|${edit.crop}|${edit.manual}|${edit.oneLight}").take(20)
        val f = File(thumbCacheDir, "$key.jpg")
        if (f.exists()) {
            BitmapFactory.decodeFile(f.absolutePath)?.let { return@withContext it }
        }
        val decision = runCatching { resolveDecision(frame, edit) }.getOrNull()
        val bmp = renderThumbnail(frame, edit, decision, maxEdge = 480) ?: return@withContext null
        runCatching {
            FileOutputStream(f).use { out -> bmp.compress(Bitmap.CompressFormat.JPEG, 88, out) }
        }
        bmp
    }

    suspend fun renderStockLabVariations(
        frame: Frame,
        baseEdit: Edit,
        changes: Map<String, Double>,
        axisKey: String,
    ): List<StockLabVariation> = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(baseEdit.index) { return@withContext emptyList() }
        val axis = stock.axes?.get(axisKey) ?: return@withContext emptyList()
        val base = stock.baseline ?: return@withContext emptyList()
        val decision = resolveDecision(frame, baseEdit)
        val dg = needsDaylightGate(frame, baseEdit)
        val wn = getWorking(frame, dg)
        val small = downscaleIfNeeded(wn.raster, 360)

        try {
            val x = changes[axisKey] ?: 0.0
            val gap = min(axis.gap, floor((axis.hi - axis.lo) / (5.0 * axis.step) + 1e-8) * axis.step).coerceAtLeast(axis.step)
            val center = max(4 - ((axis.hi - x) / gap + 1e-8).toInt(), min(2, ((x - axis.lo) / gap + 1e-8).toInt()))
            val validPaper = if (stock.paper && baseEdit.paper != null && catalog.paperModels.containsKey(baseEdit.paper)) baseEdit.paper else null
            val file = materials.stockFile(stock, validPaper)

            (0..4).map { i ->
                val v = (x + (i - center) * gap).coerceIn(axis.lo, axis.hi)
                val stepChanges = changes.toMutableMap().apply { put(axisKey, v) }
                val draft = VirtualStock(
                    name = "Draft",
                    parent = stock.parent,
                    revision = stock.revision,
                    renderer = stock.model,
                    transform = catalog.transform,
                    changes = stepChanges,
                )
                val profileData = DoubleArray(777)
                val crop = Framing.pixels(baseEdit.crop, small.width, small.height)
                val bmp = Bitmap.createBitmap(crop.w, crop.h, Bitmap.Config.ARGB_8888)
                val ok = engineMutex.withLock {
                    val basePtr = getOrLoadBaseStockLocked(stock, validPaper, baseEdit.oneLight)
                    val draftPtr = NativeEngine.nativeCreateDraftFrom(basePtr, file.absolutePath, draft.controlsArray, profileData)
                    if (draftPtr == 0L) false
                    else try {
                        val (controls, filter) = buildControls(stock, draftPtr, baseEdit.copy(virtual = draft), decision, small.width, small.height, max(wn.nativeWidth, wn.nativeHeight))
                        NativeEngine.nativeRenderToBitmap(
                            draftPtr, small.handle, controls, baseEdit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h, bmp,
                        )
                    } finally {
                        NativeEngine.nativeCloseStock(draftPtr)
                    }
                }
                val profile = if (ok) parseProfile(profileData, base, stepChanges["interaction"] ?: 0.0) else null
                if (!ok) bmp.recycle()
                StockLabVariation(v, if (ok) bmp else null, profile)
            }
        } finally {
            if (small !== wn.raster) small.close()
        }
    }

    private fun parseProfile(data: DoubleArray, base: StockProfile, interactionDelta: Double): StockProfile {
        fun rows(start: Int, count: Int) = (0..2).map { i ->
            val at = start + count * i
            List(count) { j -> data[at + j] }
        }
        return StockProfile(
            sensitivity = rows(0, 81),
            dyes = rows(243, 81),
            curves = rows(486, 97),
            base = base.base,
            interaction = base.interaction + interactionDelta,
        )
    }

    suspend fun encodeRecipe(frame: Frame, edit: Edit): String = withContext(Dispatchers.IO) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val dg = needsDaylightGate(frame, edit)
        val wn = getWorking(frame, dg)
        val decision = resolveDecision(frame, edit)
        val wbForRecipe = if (!edit.oneLight && stock.usesLabTiming && frame.isRaw(catalog)) wn.sceneWB else null
        RecipeCodec.encode(frame, edit, decision, catalog, wn.anchor, wbForRecipe)
    }

    suspend fun tryReplayRecipe(jsonText: String, frame: Frame): Edit? = withContext(Dispatchers.IO) {
        runCatching { RecipeCodec.decodeAndReplay(jsonText, frame, catalog) }.getOrNull()
            ?: if (frame.isRaw(catalog)) {
                runCatching {
                    val wn = getWorking(frame, daylightGate = true)
                    RecipeCodec.decodeAndReplay(jsonText, frame, catalog, anchorOverride = wn.anchor)
                }.getOrNull()
            } else null
    }

    suspend fun readRawFraming(frame: Frame): List<Double>? = withContext(Dispatchers.IO) {
        if (!frame.isRaw(catalog)) return@withContext null
        Framing.cameraCrop(NativeEngine.nativeReadRawFraming(store.frameFile(frame).absolutePath))
    }

    suspend fun export(
        frame: Frame,
        edit: Edit,
        format: ExportFormat,
        includeSidecar: Boolean,
        customStem: String? = null,
    ): ExportResult = withContext(Dispatchers.IO) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val decision = resolveDecision(frame, edit)
        val dg = needsDaylightGate(frame, edit)
        val sourceFile = store.frameFile(frame)

        // Decode at full native resolution
        val nativeRaster: NativeRaster
        var anchor = frame.anchor
        var sceneWB: DoubleArray? = null

        when {
            frame.isRaw(catalog) -> {
                val meta = DoubleArray(6)
                val wb = DoubleArray(3)
                val handle = NativeEngine.nativeDecodeRaw(sourceFile.absolutePath, 0, if (dg) 1 else 0, meta, wb)
                if (handle == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
                nativeRaster = NativeRaster(handle, meta[1].toInt(), meta[2].toInt())
                anchor = meta[5]
                if (wb.all { it.isFinite() }) sceneWB = wb
            }
            frame.extension == "tif" || frame.extension == "tiff" -> {
                val dims = IntArray(2)
                val handle = NativeEngine.nativeDecodeTiff(sourceFile.absolutePath, dims)
                if (handle == 0L) throw IllegalStateException("Unsupported TIFF.")
                nativeRaster = NativeRaster(handle, dims[0], dims[1])
            }
            else -> {
                val bmp = decodeOrientedBitmap(sourceFile, maxEdge = 0)
                    ?: throw IllegalStateException("Could not decode image.")
                val h = NativeEngine.nativeCreateRasterFromBitmap(bmp)
                val w = bmp.width
                val ht = bmp.height
                bmp.recycle()
                if (h == 0L) throw IllegalStateException("Could not prepare raster.")
                nativeRaster = NativeRaster(h, w, ht)
            }
        }

        val stem = (customStem ?: "${frame.name} - ${edit.stockName(catalog)}").replace("/", "-")
        val outDir = File(exportCacheDir, "${System.currentTimeMillis()}_${System.nanoTime()}").apply { mkdirs() }
        val crop = Framing.pixels(edit.crop, nativeRaster.width, nativeRaster.height)

        var actualFormat = format
        var fellBack = false
        var bitDepth = if (format == ExportFormat.PNG || format == ExportFormat.TIFF) 16 else 8
        val outFile: File

        try {
            if (format == ExportFormat.PNG || format == ExportFormat.TIFF) {
                outFile = File(outDir, "$stem.${format.ext}")
                val err = engineMutex.withLock {
                    withStockLocked(stock, edit, sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(
                            stock, stockPtr, edit, decision, nativeRaster.width, nativeRaster.height,
                            max(nativeRaster.width, nativeRaster.height),
                        )
                        NativeEngine.nativeExport16Bit(
                            outFile.absolutePath, format == ExportFormat.TIFF,
                            stockPtr, nativeRaster.handle, controls, edit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h,
                        )
                    }
                }
                if (err != null) throw IllegalStateException(err)
            } else if (format == ExportFormat.HEIC) {
                val linearHandle = engineMutex.withLock {
                    withStockLocked(stock, edit, sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(
                            stock, stockPtr, edit, decision, nativeRaster.width, nativeRaster.height,
                            max(nativeRaster.width, nativeRaster.height),
                        )
                        NativeEngine.nativeRenderToLinear(
                            stockPtr, nativeRaster.handle, controls, edit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h,
                        )
                    }
                }
                if (linearHandle == 0L) throw IllegalStateException("The print could not be developed.")
                try {
                    val linW = NativeEngine.nativeRasterWidth(linearHandle)
                    val linH = NativeEngine.nativeRasterHeight(linearHandle)
                    val heicFile = File(outDir, "$stem.heic")
                    if (Heic10BitEncoder.encode(linearHandle, linW, linH, heicFile, quality = 96)) {
                        outFile = heicFile
                        bitDepth = 10
                    } else {
                        val bmp = Bitmap.createBitmap(linW, linH, Bitmap.Config.ARGB_8888)
                        try {
                            if (!NativeEngine.nativeLinearToBitmap(linearHandle, bmp)) {
                                throw IllegalStateException("The print could not be converted to 8-bit.")
                            }
                            if (writeHeic(bmp, heicFile, quality = 96)) {
                                outFile = heicFile
                                bitDepth = 8
                            } else {
                                Log.w(tag, "HEIC encoder unavailable; falling back to JPEG 96%")
                                actualFormat = ExportFormat.JPEG
                                fellBack = true
                                bitDepth = 8
                                outFile = File(outDir, "$stem.jpg")
                                FileOutputStream(outFile).use { out ->
                                    bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                                }
                            }
                        } finally {
                            bmp.recycle()
                        }
                    }
                } finally {
                    NativeEngine.nativeReleaseRaster(linearHandle)
                }
            } else {
                val bmp = Bitmap.createBitmap(crop.w, crop.h, Bitmap.Config.ARGB_8888)
                try {
                    val ok = engineMutex.withLock {
                        withStockLocked(stock, edit, sceneWB) { stockPtr ->
                            val (controls, filter) = buildControls(
                                stock, stockPtr, edit, decision, nativeRaster.width, nativeRaster.height,
                                max(nativeRaster.width, nativeRaster.height),
                            )
                            NativeEngine.nativeRenderToBitmap(
                                stockPtr, nativeRaster.handle, controls, edit.finish.seed.toInt(), filter,
                                crop.x, crop.y, crop.w, crop.h, bmp,
                            )
                        }
                    }
                    if (!ok) throw IllegalStateException("The print could not be developed.")
                    outFile = File(outDir, "$stem.jpg")
                    FileOutputStream(outFile).use { out ->
                        bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                    }
                } finally {
                    bmp.recycle()
                }
            }
        } finally {
            nativeRaster.close()
        }

        val sidecar = if (includeSidecar) {
            val wbForRecipe = if (!edit.oneLight && stock.usesLabTiming && frame.isRaw(catalog)) sceneWB else null
            val json = RecipeCodec.encode(frame, edit, decision, catalog, anchor, wbForRecipe)
            File(outDir, "${outFile.name}.film.json").also { it.writeText(json) }
        } else null

        ExportResult(outFile, actualFormat, sidecar, fellBack, bitDepth)
    }

    /**
     * Develops a temporary camera capture (RAW DNG or JPEG fallback) directly into a HEIC/JPEG
     * print without saving the RAW into Library or keeping a working-negative cache on disk.
     */
    suspend fun developTempCapture(
        sourceFile: File,
        isRaw: Boolean,
        stem: String,
        shotEdit: Edit,
        shotAspect: CameraAspect,
        shotEv: Float,
        labTechEnabled: Boolean,
        format: ExportFormat = ExportFormat.HEIC,
        includeSidecar: Boolean = false,
    ): EphemeralExportResult = withContext(Dispatchers.IO) {
        val stock = catalog.stocks.getOrElse(shotEdit.index) { catalog.stocks.first() }
        val effectiveEdit = if (isRaw) shotEdit else shotEdit.copy(oneLight = false)
        val dg = isRaw && (effectiveEdit.oneLight || stock.usesLabTiming)

        val nativeRaster: NativeRaster
        var anchor = 0.0
        var sceneWB: DoubleArray? = null

        if (isRaw) {
            val meta = DoubleArray(6)
            val wb = DoubleArray(3)
            val handle = NativeEngine.nativeDecodeRaw(sourceFile.absolutePath, 0, if (dg) 1 else 0, meta, wb)
            if (handle == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
            nativeRaster = NativeRaster(handle, meta[1].toInt(), meta[2].toInt())
            anchor = meta[5]
            if (wb.all { it.isFinite() }) sceneWB = wb
        } else {
            val bmp = decodeOrientedBitmap(sourceFile, maxEdge = 0)
                ?: throw IllegalStateException("Could not decode image.")
            val h = NativeEngine.nativeCreateRasterFromBitmap(bmp)
            val w = bmp.width
            val ht = bmp.height
            bmp.recycle()
            if (h == 0L) throw IllegalStateException("Could not prepare raster.")
            nativeRaster = NativeRaster(h, w, ht)
        }

        val outDir = File(exportCacheDir, "${System.currentTimeMillis()}_${System.nanoTime()}").apply { mkdirs() }
        var actualFormat = format
        var fellBack = false
        var bitDepth = 8
        val outFile: File
        val thumb: Bitmap?
        val finalEdit: Edit
        val decision: Decision

        try {
            val cropRect = Framing.cameraShotCrop(nativeRaster.width, nativeRaster.height, shotAspect)
            val manualWithEv = if (kotlin.math.abs(shotEv) >= 0.05f) {
                effectiveEdit.manual + (Control.EXPOSURE to shotEv.toDouble().coerceIn(-2.0, 2.0))
            } else effectiveEdit.manual
            finalEdit = effectiveEdit.copy(
                crop = cropRect,
                assisted = labTechEnabled,
                frozen = null,
                manual = manualWithEv,
            )

            decision = if (!finalEdit.assisted || stock.id == "neutral") {
                Decision()
            } else {
                val meterInput = downscaleIfNeeded(nativeRaster, 1440)
                try {
                    meterRaster(meterInput, isRaw, stock, finalEdit, sceneWB, cacheFrameId = null)
                } finally {
                    if (meterInput !== nativeRaster) meterInput.close()
                }
            }

            val crop = Framing.pixels(finalEdit.crop, nativeRaster.width, nativeRaster.height)
            val cleanStem = stem.replace("/", "-")

            if (format == ExportFormat.HEIC) {
                val linearHandle = engineMutex.withLock {
                    withStockLocked(stock, finalEdit, sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(
                            stock, stockPtr, finalEdit, decision, nativeRaster.width, nativeRaster.height,
                            max(nativeRaster.width, nativeRaster.height),
                        )
                        NativeEngine.nativeRenderToLinear(
                            stockPtr, nativeRaster.handle, controls, finalEdit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h,
                        )
                    }
                }
                if (linearHandle == 0L) throw IllegalStateException("The print could not be developed.")
                try {
                    val linW = NativeEngine.nativeRasterWidth(linearHandle)
                    val linH = NativeEngine.nativeRasterHeight(linearHandle)
                    val edge = max(linW, linH)
                    val scale = if (edge > 480) 480.0 / edge else 1.0
                    val tw = max(1, (linW * scale).roundToInt())
                    val th = max(1, (linH * scale).roundToInt())
                    thumb = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888).also { t ->
                        NativeEngine.nativeLinearToBitmap(linearHandle, t)
                    }

                    val heicFile = File(outDir, "$cleanStem.heic")
                    if (Heic10BitEncoder.encode(linearHandle, linW, linH, heicFile, quality = 96)) {
                        outFile = heicFile
                        bitDepth = 10
                    } else {
                        val bmp = Bitmap.createBitmap(linW, linH, Bitmap.Config.ARGB_8888)
                        try {
                            if (!NativeEngine.nativeLinearToBitmap(linearHandle, bmp)) {
                                throw IllegalStateException("The print could not be converted to 8-bit.")
                            }
                            if (writeHeic(bmp, heicFile, quality = 96)) {
                                outFile = heicFile
                                bitDepth = 8
                            } else {
                                Log.w(tag, "HEIC encoder unavailable; falling back to JPEG 96%")
                                actualFormat = ExportFormat.JPEG
                                fellBack = true
                                bitDepth = 8
                                outFile = File(outDir, "$cleanStem.jpg")
                                FileOutputStream(outFile).use { out ->
                                    bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                                }
                            }
                        } finally {
                            bmp.recycle()
                        }
                    }
                } finally {
                    NativeEngine.nativeReleaseRaster(linearHandle)
                }
            } else {
                val bmp = Bitmap.createBitmap(crop.w, crop.h, Bitmap.Config.ARGB_8888)
                try {
                    val ok = engineMutex.withLock {
                        withStockLocked(stock, finalEdit, sceneWB) { stockPtr ->
                            val (controls, filter) = buildControls(
                                stock, stockPtr, finalEdit, decision, nativeRaster.width, nativeRaster.height,
                                max(nativeRaster.width, nativeRaster.height),
                            )
                            NativeEngine.nativeRenderToBitmap(
                                stockPtr, nativeRaster.handle, controls, finalEdit.finish.seed.toInt(), filter,
                                crop.x, crop.y, crop.w, crop.h, bmp,
                            )
                        }
                    }
                    if (!ok) throw IllegalStateException("The print could not be developed.")

                    val edge = max(bmp.width, bmp.height)
                    thumb = if (edge > 480) {
                        val scale = 480.0 / edge
                        Bitmap.createScaledBitmap(
                            bmp,
                            max(1, (bmp.width * scale).roundToInt()),
                            max(1, (bmp.height * scale).roundToInt()),
                            true,
                        )
                    } else {
                        bmp.copy(Bitmap.Config.ARGB_8888, false)
                    }

                    outFile = File(outDir, "$cleanStem.jpg")
                    FileOutputStream(outFile).use { out ->
                        bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                    }
                } finally {
                    bmp.recycle()
                }
            }
        } finally {
            nativeRaster.close()
        }

        val sidecar = if (includeSidecar) {
            val sourceHash = store.sha256File(sourceFile)
            val ext = if (isRaw) "dng" else "jpg"
            val ephemeralFrame = Frame(
                id = sourceHash,
                name = stem,
                file = "original.$ext",
                width = nativeRaster.width,
                height = nativeRaster.height,
                anchor = anchor,
                createdMs = System.currentTimeMillis(),
            )
            val wbForRecipe = if (!finalEdit.oneLight && stock.usesLabTiming && isRaw) sceneWB else null
            val json = RecipeCodec.encode(ephemeralFrame, finalEdit, decision, catalog, anchor, wbForRecipe)
            File(outDir, "${outFile.name}.film.json").also { it.writeText(json) }
        } else null

        EphemeralExportResult(outFile, actualFormat, sidecar, thumb, fellBack, bitDepth)
    }

    private fun writeHeic(bitmap: Bitmap, dest: File, quality: Int): Boolean {
        return runCatching {
            val writer = HeifWriter.Builder(dest.absolutePath, bitmap.width, bitmap.height, HeifWriter.INPUT_MODE_BITMAP)
                .setQuality(quality)
                .setGridEnabled(true)
                .setMaxImages(1)
                .build()
            writer.start()
            writer.addBitmap(bitmap)
            writer.stop(15_000)
            writer.close()
            dest.exists() && dest.length() > 100
        }.getOrElse {
            Log.w(tag, "HeifWriter failed: ${it.message}")
            dest.delete()
            false
        }
    }

    fun listGalleryNames(relativeSubdir: String): Set<String> {
        val names = mutableSetOf<String>()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return names
        val cr = context.contentResolver
        val selection = "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
        val args = arrayOf("$relativeSubdir%")
        runCatching {
            cr.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                selection,
                args,
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    c.getString(0)?.let { names.add(it) }
                }
            }
        }
        return names
    }

    fun saveToGallery(file: File, mimeType: String, relativeSubdir: String = "DCIM/Film Computer"): Uri? {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativeSubdir)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val collection = if (mimeType == "application/json") {
            MediaStore.Downloads.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val cr = context.contentResolver
        val uri = cr.insert(collection, values) ?: return null
        return runCatching {
            cr.openOutputStream(uri)?.use { out ->
                FileInputStream(file).use { input -> input.copyTo(out, 256 * 1024) }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                cr.update(uri, done, null, null)
            }
            uri
        }.getOrElse {
            cr.delete(uri, null, null)
            null
        }
    }

    fun shareUri(file: File): Uri =
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)

    private fun decodeOrientedBitmap(file: File, maxEdge: Int): Bitmap? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(file)
            ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                if (maxEdge > 0) {
                    val edge = max(info.size.width, info.size.height)
                    if (edge > maxEdge) {
                        val scale = maxEdge.toDouble() / edge
                        decoder.setTargetSize(
                            max(1, (info.size.width * scale).roundToInt()),
                            max(1, (info.size.height * scale).roundToInt()),
                        )
                    }
                }
            }.let { bmp ->
                if (bmp.config == Bitmap.Config.ARGB_8888) bmp
                else bmp.copy(Bitmap.Config.ARGB_8888, false).also { bmp.recycle() }
            }
        } else {
            val opts = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
            val raw = BitmapFactory.decodeFile(file.absolutePath, opts) ?: return null
            val exif = runCatching { ExifInterface(file.absolutePath) }.getOrNull()
            val orient = exif?.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                ?: ExifInterface.ORIENTATION_NORMAL
            val m = Matrix()
            when (orient) {
                ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
                else -> return raw
            }
            Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true).also { raw.recycle() }
        }
    }
}
