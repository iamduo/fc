package studio.filmcomputer.android.core

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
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

data class ScanPreview(val bitmap: Bitmap, val clipping: FloatArray, val scopes: ScanScopes?)

/** Shared core scopes are row-major with row zero at the bottom of the chart. */
class ScanScopes internal constructor(data: FloatArray) {
    private var offset = 0
    private fun FloatArray.read(count: Int): FloatArray =
        copyOfRange(offset, offset + count).also { offset += count }

    val histR = data.read(64)
    val histG = data.read(64)
    val histB = data.read(64)
    val histLuma = data.read(64)
    val histInput = data.read(64)
    val waveLuma = data.read(64 * 32)
    val waveR = data.read(64 * 32)
    val waveG = data.read(64 * 32)
    val waveB = data.read(64 * 32)
    val vectorscope = data.read(40 * 40)
    val zoneCasts = data.read(6)
}

data class ScanNeutralSample(
    val ok: Boolean, val reason: String, val fullWarmth: Double, val fullTint: Double,
    val halfWarmth: Double, val halfTint: Double, val limited: Boolean,
)

data class ScanBalanceSuggestion(
    val withheld: Boolean, val reason: String, val neutralWarmth: Double, val neutralTint: Double,
    val warmerWarmth: Double, val coolerWarmth: Double, val baseTint: Double, val confidence: Double,
)

data class ExportResult(
    val file: File,
    val actualFormat: ExportFormat,
    val sidecarFile: File?,
    val fellBackFromHeic: Boolean = false,
)

data class EphemeralExportResult(
    val file: File,
    val actualFormat: ExportFormat,
    val sidecarFile: File?,
    val thumbnail: Bitmap?,
    val fellBackFromHeic: Boolean = false,
)

data class StockLabVariation(
    val value: Double,
    val bitmap: Bitmap?,
    val profile: StockProfile?,
)

data class GalleryMediaEntry(
    val uri: Uri,
    val displayName: String,
    val relativePath: String,
    val dateTakenMs: Long?,
)

class DarkroomEngine(
    private val context: Context,
    val materials: MaterialsManager,
    val store: LibraryStore,
) {
    private val tag = "DarkroomEngine"
    private val workingMaxEdge = 1440
    private val maxValidWorkingBytes = 32L * 1024 * 1024 // 1440×1440×3×4B = 24.9 MB max
    private val workingCacheDir = File(context.cacheDir, "WorkingNegative-v1").apply { mkdirs() }
    private val thumbCacheDir = File(context.cacheDir, "Thumbs-v1").apply { mkdirs() }
    private val exportCacheDir = File(context.cacheDir, "exports").apply { mkdirs() }
    var linkedSourceResolver: ((Frame) -> Uri?)? = null
    var onFrameMetadataUpdated: ((Frame) -> Unit)? = null

    /**
     * Reclaims oversized (>32 MB) legacy unscaled `.fcr` working negatives and stale temp files
     * left behind if the OS froze or killed the process mid-import.
     */
    fun cleanupCacheOnStartup(): Long {
        var reclaimed = 0L
        workingCacheDir.listFiles()?.forEach { f ->
            if (f.isFile && f.name.endsWith(".fcr") && f.length() > maxValidWorkingBytes) {
                val len = f.length()
                if (f.delete()) reclaimed += len
            }
        }
        context.cacheDir.listFiles()?.forEach { f ->
            if (f.isFile && (f.name.startsWith("import_") || f.name.startsWith("stage_"))) {
                val len = f.length()
                if (f.delete()) reclaimed += len
            }
        }
        if (reclaimed > 0L) {
            Log.i(tag, "Reclaimed ${reclaimed / (1024 * 1024)} MB of stale/oversized cache")
        }
        return reclaimed
    }

    fun deleteFrameCaches(frameId: String) {
        cameraProfileCache.remove(frameId)
        meterCache.keys.filter { it.frameId == frameId }.forEach { meterCache.remove(it) }
        val closedHandles = mutableSetOf<Long>()
        synchronized(workingCache) {
            workingCache.keys.filter { it.frameId == frameId }.forEach { key ->
                workingCache.remove(key)?.raster?.let {
                    closedHandles.add(it.handle)
                    it.close()
                }
            }
        }
        if (closedHandles.isNotEmpty()) {
            synchronized(cpuPreviewLock) {
                val it = cpuPreviews.entries.iterator()
                while (it.hasNext()) {
                    val entry = it.next()
                    if (entry.key.rasterHandle in closedHandles) {
                        NativeEngine.nativeCpuPreviewClose(entry.value.handle)
                        it.remove()
                    }
                }
            }
        }
        workingCacheDir.listFiles { file -> file.name.startsWith("$frameId-") && file.extension == "fcr" }
            ?.forEach { it.delete() }
    }

    fun sha256AndSize(uri: Uri): Pair<String, Long>? {
        return runCatching {
            val md = MessageDigest.getInstance("SHA-256")
            val buf = ByteArray(256 * 1024)
            var total = 0L
            context.contentResolver.openInputStream(uri)?.use { input ->
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    md.update(buf, 0, n)
                    total += n
                }
            } ?: return null
            val hex = md.digest().joinToString("") { "%02x".format(it) }
            hex to total
        }.getOrNull()
    }

    fun findGalleryMediaUri(displayName: String, preferredSubdir: String? = null): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val subdirs = buildList {
            if (!preferredSubdir.isNullOrBlank()) add(preferredSubdir)
            add(FilmStoragePaths.CAMERA_RAW)
            add(FilmStoragePaths.ROLL)
            add(FilmStoragePaths.DCIM_FILM_COMPUTER)
        }.distinct()
        val cr = context.contentResolver
        val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val trashClause = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            " AND ${MediaStore.MediaColumns.IS_TRASHED} = 0"
        } else ""
        for (dir in subdirs) {
            val trimmed = dir.trimEnd('/')
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND " +
                "(${MediaStore.MediaColumns.RELATIVE_PATH} = ? OR ${MediaStore.MediaColumns.RELATIVE_PATH} = ?) AND " +
                "${MediaStore.MediaColumns.IS_PENDING} = 0$trashClause"
            val args = arrayOf(displayName, "$trimmed/", trimmed)
            val found = runCatching {
                cr.query(collection, arrayOf(MediaStore.MediaColumns._ID), selection, args, null)?.use { c ->
                    if (c.moveToFirst()) ContentUris.withAppendedId(collection, c.getLong(0)) else null
                }
            }.getOrNull()
            if (found != null) return found
        }
        return null
    }

    fun <T> withSourceFile(frame: Frame, block: (File) -> T): T {
        val local = store.frameFile(frame)
        if (local.exists()) return block(local)

        val candidates = buildList<Uri> {
            frame.sourceUri?.let { raw -> runCatching { Uri.parse(raw) }.getOrNull()?.let(::add) }
            findGalleryMediaUri(frame.externalDisplayName, frame.sourceRelativePath)?.let { if (it !in this) add(it) }
            linkedSourceResolver?.invoke(frame)?.let { if (it !in this) add(it) }
        }
        val ext = frame.extension.ifBlank { "dng" }
        for (uri in candidates) {
            val tmp = File(context.cacheDir, "stage_${System.nanoTime()}.$ext")
            val copied = runCatching {
                context.contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(tmp).use { output -> input.copyTo(output, 256 * 1024) }
                } != null && tmp.exists() && tmp.length() > 0L
            }.getOrDefault(false)
            if (copied) {
                if (uri.toString() != frame.sourceUri || frame.sourceSize != tmp.length()) {
                    store.saveFrame(frame.copy(sourceUri = uri.toString(), sourceSize = tmp.length()))
                }
                return try {
                    block(tmp)
                } finally {
                    tmp.delete()
                }
            }
            tmp.delete()
        }
        throw IllegalStateException(
            "Original file ${frame.externalDisplayName} could not be read from ${frame.sourceRelativePath ?: "storage"}."
        )
    }

    private data class StockKey(
        val stockId: String,
        val paper: String?,
        val oneLight: Boolean,
        val asymDir: Boolean = false,
        val twoPopGrain: Boolean = false,
    )
    private data class TimedStockKey(
        val base: StockKey,
        val wb0: Long,
        val wb1: Long,
        val wb2: Long,
    )
    private data class DraftStockKey(
        val base: StockKey,
        val fingerprint: String,
    )
    private data class CpuPreviewKey(
        val rasterHandle: Long,
        val maxEdge: Int,
    )
    private data class CpuPreviewEntry(
        val handle: Long,
        val width: Int,
        val height: Int,
    )

    // Independent rendering lanes own disjoint C++ Material* instances so
    // background strips, contact thumbs, neighbor prefetches, and exports
    // never block interactive Develop or Finish drags on a shared mutex.
    private class StockLane(val maxBase: Int = 6, val maxTimed: Int = 6) {
        val mutex = Mutex()
        val baseStocks = LinkedHashMap<StockKey, Long>(16, 0.75f, true)
        val timedStocks = LinkedHashMap<TimedStockKey, Long>(8, 0.75f, true)
        var draftKey: DraftStockKey? = null
        var draftPtr: Long = 0L

        fun clearDraftLocked() {
            if (draftPtr != 0L) {
                NativeEngine.nativeCloseStock(draftPtr)
                draftPtr = 0L
                draftKey = null
            }
        }
    }

    private data class WorkingKey(
        val frameId: String,
        val daylightGate: Boolean,
        val anchor: Double? = null,
        val hasCameraCurve: Boolean = false,
        val highlightRecovery: Boolean = false,
        val rawNoiseMode: Int = 0,
        val rawBradford: Boolean = false,
        val lensShadingMilli: Int = 0,
    ) {
        // A null anchor requests a fresh meter. Separate Camera Exposure curves
        // from Linear RAW even when both use a zero scalar anchor.
        val name = "$frameId-${if (daylightGate) "dg" else "std"}" +
            (anchor?.let { "-ev${java.lang.Double.doubleToLongBits(it).toULong().toString(16)}" } ?: "") +
            (if (hasCameraCurve) "-p${RAWExposure.CURRENT_PROFILE_VERSION}" else "") +
            (if (highlightRecovery) "-hr" else "") +
            (when (rawNoiseMode) {
                0 -> ""
                1 -> "-bcc"
                else -> "-nr$rawNoiseMode"
            }) +
            (if (rawBradford) "-br" else "") +
            (if (lensShadingMilli > 0) "-ls$lensShadingMilli" else "")
    }

    private val interactiveLane = StockLane(maxBase = 6, maxTimed = 6)
    private val backgroundLane = StockLane(maxBase = 6, maxTimed = 6)
    private val cpuPreviewLock = Any()
    private val cpuPreviews = LinkedHashMap<CpuPreviewKey, CpuPreviewEntry>(4, 0.75f, true)
    private val meterCache = ConcurrentHashMap<MeterCacheKey, Decision>()
    private val workingCache = LinkedHashMap<WorkingKey, WorkingNegative>(4, 0.75f, true)
    private val facesCache = ConcurrentHashMap<String, DoubleArray>()
    private data class CameraMeta(
        val exposure: CameraExposure,
        val cameraModel: String,
        val dngBaselineEV: Double,
    )

    private val cameraProfileCache = ConcurrentHashMap<String, CameraMeta>()

    private fun readCameraMetadata(file: File, extension: String): CameraMeta {
        val ext = extension.lowercase(Locale.US)
        if (ext != "dng" && catalog.cameraProfiles.keys.none { it.startsWith("$ext/") }) {
            return CameraMeta(CameraExposure(), "", 0.0)
        }
        val outDngEv = DoubleArray(1)
        val camera = NativeEngine.nativeReadCameraMetadata(file.absolutePath, outDngEv)
            ?: return CameraMeta(CameraExposure(), "", 0.0)
        val dngEv = outDngEv[0].takeIf { it.isFinite() && abs(it) <= 8.0 } ?: 0.0
        val exp = CameraExposure.resolve(ext, camera, dngEv, catalog)
        return CameraMeta(exp, camera, dngEv)
    }

    fun readCameraExposure(file: File, extension: String): CameraExposure =
        readCameraMetadata(file, extension).exposure

    fun ensureCameraProfile(frame: Frame): Frame {
        if (!frame.isRaw(catalog)) return frame
        if (frame.cameraModel != null) {
            val resolved = CameraExposure.resolve(frame.extension, frame.cameraModel, frame.dngBaselineEV ?: 0.0, catalog)
            if (frame.cameraEV == resolved.legacyEV && frame.cameraCurve == resolved.curve) return frame
            val refreshed = frame.copy(cameraEV = resolved.legacyEV, cameraCurve = resolved.curve)
            store.saveFrame(refreshed)
            onFrameMetadataUpdated?.invoke(refreshed)
            return refreshed
        }
        cameraProfileCache[frame.id]?.let { cached ->
            val resolved = CameraExposure.resolve(frame.extension, cached.cameraModel, cached.dngBaselineEV, catalog)
            return frame.copy(
                cameraEV = resolved.legacyEV,
                cameraCurve = resolved.curve,
                cameraModel = cached.cameraModel,
                dngBaselineEV = cached.dngBaselineEV,
            )
        }
        val meta = runCatching {
            withSourceFile(frame) { readCameraMetadata(it, frame.extension) }
        }.getOrElse {
            Log.w(tag, "Could not read camera metadata for ${frame.name}", it)
            return frame
        }
        cameraProfileCache[frame.id] = meta
        val updated = frame.copy(
            cameraEV = meta.exposure.legacyEV,
            cameraCurve = meta.exposure.curve,
            cameraModel = meta.cameraModel,
            dngBaselineEV = meta.dngBaselineEV,
        )
        store.saveFrame(updated)
        onFrameMetadataUpdated?.invoke(updated)
        return updated
    }

    suspend fun readExposureCompensation(frame: Frame): Double? = withContext(Dispatchers.IO) {
        fun parseBias(exif: ExifInterface): Double? {
            val v = exif.getAttributeDouble(ExifInterface.TAG_EXPOSURE_BIAS_VALUE, Double.NaN)
            return v.takeIf { it.isFinite() }
        }
        val local = store.frameFile(frame)
        if (local.exists()) {
            return@withContext runCatching { parseBias(ExifInterface(local.absolutePath)) }.getOrNull()
        }
        val candidates = buildList<Uri> {
            frame.sourceUri?.let { raw -> runCatching { Uri.parse(raw) }.getOrNull()?.let(::add) }
            findGalleryMediaUri(frame.externalDisplayName, frame.sourceRelativePath)?.let { if (it !in this) add(it) }
            linkedSourceResolver?.invoke(frame)?.let { if (it !in this) add(it) }
        }
        for (uri in candidates) {
            val found = runCatching {
                context.contentResolver.openInputStream(uri)?.use { stream ->
                    parseBias(ExifInterface(stream))
                }
            }.getOrNull()
            if (found != null) return@withContext found
        }
        null
    }

    val catalog: Catalog get() = checkNotNull(materials.catalog) { "Materials not loaded yet." }

    private fun versionHash(): Long {
        var h = -3750763034362895579L // 14695981039346656037 unsigned
        for (b in catalog.inputVersion.toByteArray(Charsets.UTF_8)) {
            h = h xor (b.toLong() and 0xFFL)
            h *= 1099511628211L
        }
        return h
    }

    private fun getOrLoadBaseStockLocked(
        lane: StockLane,
        stock: Stock,
        paper: String?,
        oneLight: Boolean,
        asymDir: Boolean = false,
        twoPopGrain: Boolean = false,
    ): Long {
        val validPaper = stock.overridePaper(paper, catalog)
        val ol = oneLight && stock.hasOneLightEnlarger
        val ad = asymDir && stock.supportsNegativeFidelity
        val tp = twoPopGrain && stock.supportsNegativeFidelity
        val key = StockKey(stock.id, validPaper, ol, ad, tp)
        lane.baseStocks[key]?.let { return it }
        val file = materials.stockFile(stock)
        val ptr = NativeEngine.nativeLoadStock(
            file.absolutePath, validPaper, if (ol) 1 else 0, if (ad) 1 else 0, if (tp) 1 else 0,
        )
        if (ptr == 0L) throw IllegalStateException("Could not load stock ${stock.name} (${file.name}).")
        lane.baseStocks[key] = ptr
        // Evict oldest if too many base stocks loaded
        while (lane.baseStocks.size > lane.maxBase) {
            val eldest = lane.baseStocks.entries.first()
            if (eldest.key == key) break
            NativeEngine.nativeCloseStock(eldest.value)
            lane.baseStocks.remove(eldest.key)
        }
        return ptr
    }

    // Configure per-render mutable optical lab, output space, enlarger burn, and B&W paper state
    // on a cached stock pointer, always restoring baseline defaults on exit so subsequent renders
    // and metering see a clean stock instance.
    private fun <T> withStockOptions(stock: Stock, edit: Edit, ptr: Long, block: (Long) -> T): T {
        val fcpPath = materials.stockFile(stock).absolutePath
        val acut = if (!stock.isDigital && edit.chemicalAcutance) 1 else 0
        val glass = if (!stock.isDigital) (edit.lensGlass?.rawInt ?: 0) else 0
        val dev = if (!stock.isDigital) (edit.devProcess?.rawInt ?: 0) else 0
        val light = if (!stock.isDigital) (edit.sceneLight?.rawInt ?: 0) else 0
        val outSpace = if (stock.id != "neutral") (edit.outputSpace?.rawInt ?: 0) else 0
        val lightboxMat = if (stock.slide && edit.slideView == "lightbox") {
            val matrix = checkNotNull(stock.lightboxMatrix?.takeIf { it.size == 9 }) { "Missing lightbox calibration." }
            FloatArray(9) { matrix[it].toFloat() }
        } else null
        val burn = edit.activeEnlargerBurn(stock)?.params10()

        if (!stock.isDigital) {
            NativeEngine.nativeSetOpticalLab(ptr, fcpPath, acut, glass, dev, light)
            NativeEngine.nativeSetOutputSpace(ptr, outSpace, lightboxMat)
            NativeEngine.nativeSetEnlargerBurn(ptr, burn)
            if (stock.isBW) {
                NativeEngine.nativeSetBWPaperSplit(
                    ptr, edit.effectiveBWGrade(), edit.bwTone?.rawInt ?: 0,
                    if (edit.isBWSplitGrade(stock)) 1 else 0,
                    edit.bwSplitSoft ?: 0.0, edit.bwSplitHard ?: 0.0,
                )
            }
        } else if (stock.id == "natural") {
            NativeEngine.nativeSetOutputSpace(ptr, outSpace, null)
        }
        return try {
            block(ptr)
        } finally {
            if (!stock.isDigital) {
                if (acut != 0 || glass != 0 || dev != 0 || light != 0) {
                    NativeEngine.nativeSetOpticalLab(ptr, fcpPath, 0, 0, 0, 0)
                }
                if (outSpace != 0 || lightboxMat != null) {
                    NativeEngine.nativeSetOutputSpace(ptr, 0, null)
                }
                if (burn != null) {
                    NativeEngine.nativeSetEnlargerBurn(ptr, null)
                }
                if (stock.isBW && (abs(edit.effectiveBWGrade() - 2.0) > 1e-4 || edit.bwTone != null || edit.isBWSplitGrade(stock))) {
                    NativeEngine.nativeSetBWPaperSplit(ptr, 2.0, 0, 0, 0.0, 0.0)
                }
            } else if (stock.id == "natural" && outSpace != 0) {
                NativeEngine.nativeSetOutputSpace(ptr, 0, null)
            }
        }
    }

    private fun Edit.scanParams(stock: Stock): FloatArray? =
        activeScan(stock).takeUnless { it.isIdentity }?.params()

    private fun <T> withStockLocked(
        lane: StockLane,
        stock: Stock,
        edit: Edit,
        sceneWB: DoubleArray?,
        block: (Long) -> T,
    ): T {
        val validPaper = stock.overridePaper(edit.paper, catalog)
        val ol = edit.oneLight && stock.hasOneLightEnlarger
        val ad = edit.useAsymmetricDir(stock) && stock.supportsNegativeFidelity
        val tp = edit.useTwoPopGrain(stock) && stock.supportsNegativeFidelity
        val baseKey = StockKey(stock.id, validPaper, ol, ad, tp)
        val basePtr = getOrLoadBaseStockLocked(lane, stock, validPaper, edit.oneLight, asymDir = ad, twoPopGrain = tp)
        val virtual = edit.virtual
        if (virtual != null && virtual.validFor(stock, catalog)) {
            val dKey = DraftStockKey(baseKey, virtual.fingerprint)
            val draftPtr = if (lane.draftKey == dKey && lane.draftPtr != 0L) {
                lane.draftPtr
            } else {
                lane.clearDraftLocked()
                val file = materials.stockFile(stock, validPaper)
                val profile = DoubleArray(777)
                val created = NativeEngine.nativeCreateDraftFrom(basePtr, file.absolutePath, virtual.controlsArray, profile)
                if (created != 0L) {
                    lane.draftKey = dKey
                    lane.draftPtr = created
                }
                created
            }
            if (draftPtr != 0L) {
                return withStockOptions(stock, edit, draftPtr, block)
            }
        }
        if (!edit.oneLight && stock.usesLabTiming && sceneWB != null && sceneWB.size == 3 && sceneWB.all { it.isFinite() }) {
            val tKey = TimedStockKey(
                baseKey,
                java.lang.Double.doubleToLongBits(sceneWB[0]),
                java.lang.Double.doubleToLongBits(sceneWB[1]),
                java.lang.Double.doubleToLongBits(sceneWB[2]),
            )
            val timedPtr = lane.timedStocks[tKey] ?: run {
                val created = NativeEngine.nativeLoadStockTimedFrom(basePtr, sceneWB)
                if (created != 0L) {
                    lane.timedStocks[tKey] = created
                    while (lane.timedStocks.size > lane.maxTimed) {
                        val eldest = lane.timedStocks.entries.first()
                        if (eldest.key == tKey) break
                        NativeEngine.nativeCloseStock(eldest.value)
                        lane.timedStocks.remove(eldest.key)
                    }
                }
                created
            }
            if (timedPtr != 0L) {
                return withStockOptions(stock, edit, timedPtr, block)
            }
        }
        return withStockOptions(stock, edit, basePtr, block)
    }

    suspend fun extractShaderLuts(edit: Edit): ShaderLuts? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        interactiveLane.mutex.withLock {
            withStockLocked(interactiveLane, stock, edit, null) { ptr ->
                val filmEv = edit.offset(Control.EXPOSURE)
                val printEv = if (stock.hasPaper) edit.offset(Control.PAPER) else 0.0
                val warmth = if (stock.isBW) 0.0 else edit.offset(Control.WARMTH)
                val tint = if (stock.isBW) 0.0 else edit.offset(Control.TINT)
                val filterIdx = when {
                    stock.isBW -> edit.bwFilter?.filterSlot ?: 0
                    !stock.isDigital && edit.lens != null ->
                        catalog.lenses.indexOf(edit.lens).let { if (it >= 0) it + 1 else 0 }
                    else -> 0
                }
                NativeEngine.extractShaderLuts(ptr, filmEv, printEv, warmth, tint, filterIdx)
            }
        }
    }

    suspend fun importUri(
        uri: Uri,
        createdMsOverride: Long? = null,
        externalSourceUri: Uri? = null,
        externalRelativePath: String? = null,
        keepInternalCopy: Boolean = true,
    ): Pair<Frame, Boolean> = withContext(Dispatchers.IO) {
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
            importLocalFile(
                sourceFile = tmp,
                displayName = displayName,
                ext = ext,
                initialCropOverride = null,
                createdMsOverride = createdMsOverride,
                externalSourceUri = externalSourceUri,
                externalRelativePath = externalRelativePath,
                keepInternalCopy = keepInternalCopy,
            )
        } finally {
            tmp.delete()
        }
    }

    suspend fun importLocalFile(
        sourceFile: File,
        displayName: String,
        ext: String,
        initialCropOverride: List<Double>? = null,
        createdMsOverride: Long? = null,
        externalSourceUri: Uri? = null,
        externalRelativePath: String? = null,
        keepInternalCopy: Boolean = true,
    ): Pair<Frame, Boolean> = withContext(Dispatchers.IO) {
        val id = store.sha256File(sourceFile)
        val sourceSize = sourceFile.length()
        val existingMeta = File(store.frameDir(id), "frame.json")
        if (existingMeta.exists()) {
            val existing = store.loadFrames().firstOrNull { it.id == id }
            if (existing != null) {
                var hydrated = existing
                var changed = false
                if (hydrated.isRaw(catalog) && (hydrated.cameraModel == null || hydrated.cameraEV == null)) {
                    val camMeta = readCameraMetadata(sourceFile, hydrated.extension)
                    cameraProfileCache[hydrated.id] = camMeta
                    hydrated = hydrated.copy(
                        cameraEV = camMeta.exposure.legacyEV,
                        cameraCurve = camMeta.exposure.curve,
                        cameraModel = camMeta.cameraModel,
                        dngBaselineEV = camMeta.dngBaselineEV,
                    )
                    changed = true
                }
                if (externalSourceUri != null && hydrated.sourceUri == null) {
                    hydrated = hydrated.copy(
                        sourceUri = externalSourceUri.toString(),
                        sourceRelativePath = externalRelativePath ?: hydrated.sourceRelativePath,
                        sourceSize = if (sourceSize > 0L) sourceSize else hydrated.sourceSize,
                    )
                    changed = true
                    if (!keepInternalCopy) store.frameFile(hydrated).delete()
                }
                if (changed) store.saveFrame(hydrated)
                return@withContext hydrated to false
            }
        }

        val cleanExt = ext.lowercase(Locale.US).ifBlank { "dng" }
        val fileName = "original.$cleanExt"
        val dir = store.frameDir(id).apply { mkdirs() }
        val shouldStoreInternal = keepInternalCopy || externalSourceUri == null
        val workFile = if (shouldStoreInternal) {
            File(dir, fileName).also { sourceFile.copyTo(it, overwrite = true) }
        } else {
            sourceFile
        }

        val isRaw = cleanExt in catalog.raw
        var width = 0
        var height = 0
        var anchor = 0.0
        var cameraCrop: List<Double>? = initialCropOverride
        var cameraMeta: CameraMeta? = null

        if (isRaw) {
            val metaInfo = readCameraMetadata(workFile, cleanExt)
            cameraMeta = metaInfo
            cameraProfileCache[id] = metaInfo
            val profile = metaInfo.exposure
            val curveArr = profile.curve?.toDoubleArray()
            val defaultStock = catalog.stocks.firstOrNull()
            val defaultEdit = Edit()
            val useHR = defaultStock != null && defaultEdit.useHighlightRecovery(defaultStock)
            val noiseMode = defaultEdit.rawNoiseMode(defaultStock)
            val useRB = defaultEdit.rawBradford
            val meta = DoubleArray(6)
            val wb = DoubleArray(3)
            val handle = NativeEngine.nativeDecodeRaw(
                workFile.absolutePath, workingMaxEdge, 0,
                if (useHR) 1 else 0, noiseMode,
                if (useRB) 1 else 0, 0f,
                profile.anchor, curveArr, meta, wb,
            )
            if (handle == 0L) {
                dir.deleteRecursively()
                throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
            }
            val w = meta[1].toInt()
            val h = meta[2].toInt()
            width = meta[3].toInt()
            height = meta[4].toInt()
            anchor = meta[5]
            val rawRaster = NativeRaster(handle, w, h)
            val working = downscaleIfNeeded(rawRaster, workingMaxEdge)
            val validWb = if (wb.all { it.isFinite() }) wb else null
            saveWorkingToDisk(
                WorkingKey(
                    id, false, anchor, hasCameraCurve = curveArr != null,
                    highlightRecovery = useHR, rawNoiseMode = noiseMode,
                    rawBradford = useRB,
                ),
                working, width, height, anchor, sourceSize, validWb,
            )
            if (working !== rawRaster) working.close()
            rawRaster.close()
            if (cameraCrop == null) {
                val framing = NativeEngine.nativeReadRawFraming(workFile.absolutePath)
                cameraCrop = Framing.cameraCrop(framing)
            }
        } else if (cleanExt == "tif" || cleanExt == "tiff") {
            val dims = IntArray(2)
            val handle = NativeEngine.nativeDecodeTiff(workFile.absolutePath, dims)
            if (handle == 0L) {
                dir.deleteRecursively()
                throw IllegalStateException("Unsupported TIFF file.")
            }
            width = dims[0]
            height = dims[1]
            val full = NativeRaster(handle, width, height)
            val working = downscaleIfNeeded(full, workingMaxEdge)
            saveWorkingToDisk(WorkingKey(id, false), working, width, height, 0.0, sourceSize, null)
            if (working !== full) working.close()
            full.close()
        } else {
            val bmp = decodeOrientedBitmap(workFile, maxEdge = 0)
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
            val working = downscaleIfNeeded(full, workingMaxEdge)
            saveWorkingToDisk(WorkingKey(id, false), working, width, height, 0.0, sourceSize, null)
            if (working !== full) working.close()
            full.close()
        }

        val cleanName = displayName.ifBlank { "Frame" }
        val resolvedCreatedMs = CameraShotFilename.parse(cleanName)?.createdMs
            ?: createdMsOverride?.takeIf { it > 946_684_800_000L }
            ?: readExifCreatedMs(workFile)
            ?: System.currentTimeMillis()
        val frame = Frame(
            id = id,
            name = cleanName,
            file = fileName,
            width = width,
            height = height,
            anchor = anchor,
            createdMs = resolvedCreatedMs,
            initialCrop = cameraCrop,
            defaultRawChromaClean = isRaw,
            sourceUri = externalSourceUri?.toString(),
            sourceRelativePath = externalRelativePath,
            sourceSize = sourceSize,
            cameraEV = cameraMeta?.exposure?.legacyEV,
            cameraCurve = cameraMeta?.exposure?.curve,
            cameraModel = cameraMeta?.cameraModel,
            dngBaselineEV = cameraMeta?.dngBaselineEV,
        )
        store.saveFrame(frame)
        frame to true
    }

    private fun readExifCreatedMs(file: File): Long? {
        return runCatching {
            val exif = ExifInterface(file.absolutePath)
            val raw = exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
                ?: exif.getAttribute(ExifInterface.TAG_DATETIME)
                ?: return@runCatching null
            val parsed = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).apply {
                isLenient = false
            }.parse(raw)?.time ?: return@runCatching null
            parsed.takeIf { it > 946_684_800_000L }
        }.getOrNull()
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

    private fun workingDiskFile(key: WorkingKey): File = File(workingCacheDir, "${key.name}.fcr")

    private fun saveWorkingToDisk(
        key: WorkingKey,
        raster: NativeRaster,
        nw: Int,
        nh: Int,
        anchor: Double,
        sourceSize: Long,
        wb: DoubleArray?,
    ) {
        val f = workingDiskFile(key)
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

    private fun needsDaylightGate(frame: Frame, edit: Edit) = frame.isRaw(catalog) && edit.daylightGate(catalog)

    private suspend fun getWorking(frame: Frame, edit: Edit): WorkingNegative = withContext(Dispatchers.IO) {
        val f = ensureCameraProfile(frame)
        val isRaw = f.isRaw(catalog)
        val stock = catalog.stocks.getOrNull(edit.index)
        val daylightGate = needsDaylightGate(f, edit)
        val useHR = isRaw && stock != null && edit.useHighlightRecovery(stock)
        val noiseMode = if (isRaw) edit.rawNoiseMode(stock) else 0
        val useRB = isRaw && edit.rawBradford
        val lsMilli = if (isRaw) kotlin.math.round(edit.lensShading.coerceIn(0.0, 1.0) * 1000.0).toInt() else 0
        val camExp = edit.cameraExposure(f, catalog)
        val curveArr = camExp.curve?.toDoubleArray()
        val targetAnchor = if (isRaw) edit.inputAnchor(f, catalog) else null
        val key = WorkingKey(
            f.id, daylightGate, targetAnchor, hasCameraCurve = curveArr != null,
            highlightRecovery = useHR, rawNoiseMode = noiseMode,
            rawBradford = useRB, lensShadingMilli = lsMilli,
        )
        synchronized(workingCache) {
            workingCache[key]?.let { if (!it.raster.isClosed) return@withContext it }
        }
        val localFile = store.frameFile(f)
        val knownSourceSize = when {
            f.sourceSize > 0L -> f.sourceSize
            localFile.exists() -> localFile.length()
            else -> 0L
        }

        // Try disk cache first (no external DNG read required when cached!)
        val disk = workingDiskFile(key)
        if (disk.exists() && knownSourceSize > 0L) {
            val meta = DoubleArray(8)
            val handle = NativeEngine.nativeLoadWorkingRaster(disk.absolutePath, versionHash(), knownSourceSize, meta)
            if (handle != 0L) {
                val loaded = NativeRaster(handle, meta[0].toInt(), meta[1].toInt())
                val compact = downscaleIfNeeded(loaded, workingMaxEdge)
                val wb = doubleArrayOf(meta[5], meta[6], meta[7])
                val validWb = if (wb.all { it.isFinite() }) wb else null
                if (compact !== loaded) {
                    saveWorkingToDisk(key, compact, meta[2].toInt(), meta[3].toInt(), meta[4], knownSourceSize, validWb)
                    loaded.close()
                }
                val wn = WorkingNegative(
                    raster = compact,
                    nativeWidth = meta[2].toInt(),
                    nativeHeight = meta[3].toInt(),
                    anchor = meta[4],
                    sceneWB = validWb,
                )
                cacheWorking(key, wn)
                return@withContext wn
            }
        }

        // Decode fresh from local or external source file
        val ext = f.extension
        val (wn, actualSize) = withSourceFile(f) { file ->
            val decoded: WorkingNegative = when {
                isRaw -> {
                    val meta = DoubleArray(6)
                    val wb = DoubleArray(3)
                    val handle = NativeEngine.nativeDecodeRaw(
                        file.absolutePath, workingMaxEdge, if (daylightGate) 1 else 0,
                        if (useHR) 1 else 0, noiseMode,
                        if (useRB) 1 else 0, lsMilli / 1000f,
                        targetAnchor ?: Double.NaN, curveArr, meta, wb,
                    )
                    if (handle == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
                    val rawRaster = NativeRaster(handle, meta[1].toInt(), meta[2].toInt())
                    val working = downscaleIfNeeded(rawRaster, workingMaxEdge)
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
                    val working = downscaleIfNeeded(full, workingMaxEdge)
                    if (working !== full) full.close()
                    WorkingNegative(working, dims[0], dims[1], 0.0, null)
                }
                else -> {
                    val bmp = decodeOrientedBitmap(file, maxEdge = workingMaxEdge)
                        ?: throw IllegalStateException("Could not decode image.")
                    val h = NativeEngine.nativeCreateRasterFromBitmap(bmp)
                    val w = bmp.width
                    val ht = bmp.height
                    bmp.recycle()
                    if (h == 0L) throw IllegalStateException("Could not create raster.")
                    val r = NativeRaster(h, w, ht)
                    WorkingNegative(r, f.width, f.height, 0.0, null)
                }
            }
            decoded to file.length()
        }
        saveWorkingToDisk(key, wn.raster, wn.nativeWidth, wn.nativeHeight, wn.anchor, actualSize, wn.sceneWB)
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

        return backgroundLane.mutex.withLock {
            if (raster.isClosed) return@withLock Decision()
            val scenePtr = NativeEngine.nativeCreateScene(raster.handle, if (boxes.isEmpty()) null else boxes, count)
            if (scenePtr == 0L) return@withLock Decision(reason = "Could not analyze scene.")
            try {
                withStockLocked(backgroundLane, stock, edit.copy(slideView = "lab_scan"), sceneWB) { stockPtr ->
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
        if (stock.isDigital) return@withContext Decision(reason = if (stock.id == "natural") "Natural baseline." else "Neutral baseline.")

        val f = ensureCameraProfile(frame)
        val meterKey = MeterCacheKey.from(f, edit, catalog)
        if (meterKey != null) {
            meterCache[meterKey]?.let { return@withContext it }
        }
        val wn = getWorking(f, edit)
        val faceKey = WorkingKey(
            f.id, needsDaylightGate(f, edit), wn.anchor,
            hasCameraCurve = edit.cameraExposure(f, catalog).curve != null,
            highlightRecovery = f.isRaw(catalog) && edit.useHighlightRecovery(stock),
            rawNoiseMode = if (f.isRaw(catalog)) edit.rawNoiseMode(stock) else 0,
            rawBradford = f.isRaw(catalog) && edit.rawBradford,
            lensShadingMilli = if (f.isRaw(catalog)) kotlin.math.round(edit.lensShading.coerceIn(0.0, 1.0) * 1000.0).toInt() else 0,
        ).name
        val decision = meterRaster(wn.raster, f.isRaw(catalog), stock, edit, wn.sceneWB, cacheFrameId = faceKey)
        if (meterKey != null) {
            if (meterCache.size >= 160) meterCache.clear()
            meterCache[meterKey] = decision
        }
        decision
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
            if (stock.hasPaper) edit.total(Control.PAPER, decision) else 0.0,
            if (stock.isBW) 0.0 else edit.total(Control.WARMTH, decision),
            if (stock.isBW) 0.0 else edit.total(Control.TINT, decision),
            grain,
            f.halation,
            f.diffusion,
            f.gateMm,
            areaScale,
        )
        val filter = when {
            stock.isBW -> edit.bwFilter?.filterSlot ?: 0
            !stock.isDigital && edit.lens != null ->
                catalog.lenses.indexOf(edit.lens).let { if (it >= 0) it + 1 else 0 }
            else -> 0
        }
        return controls to filter
    }

    private fun createOutputBitmap(w: Int, h: Int, edit: Edit): Bitmap =
        if (edit.outputSpace != null) {
            Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888, true, ColorSpace.get(ColorSpace.Named.DISPLAY_P3))
        } else {
            Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        }

    private fun getOrCreateCpuPreviewLocked(wn: WorkingNegative, maxEdge: Int): CpuPreviewEntry? {
        val edge = maxEdge.coerceIn(1, workingMaxEdge)
        val key = CpuPreviewKey(wn.raster.handle, edge)
        synchronized(cpuPreviewLock) {
            cpuPreviews[key]?.let { return it }
        }
        val scaled = synchronized(wn.raster) {
            if (wn.raster.isClosed) return null
            downscaleIfNeeded(wn.raster, edge)
        }
        val createdHandle = try {
            NativeEngine.nativeCpuPreviewCreate(scaled.handle)
        } finally {
            if (scaled !== wn.raster) scaled.close()
        }
        if (createdHandle == 0L) return null
        val entry = CpuPreviewEntry(createdHandle, scaled.width, scaled.height)
        synchronized(cpuPreviewLock) {
            cpuPreviews[key] = entry
            // Keep interactive (e.g. 960 px) + settled (1440 px) previews warm without RAM bloat.
            while (cpuPreviews.size > 2) {
                val eldest = cpuPreviews.entries.first()
                if (eldest.key == key) break
                NativeEngine.nativeCpuPreviewClose(eldest.value.handle)
                cpuPreviews.remove(eldest.key)
            }
        }
        return entry
    }

    suspend fun clearInteractivePreviewCache() {
        interactiveLane.mutex.withLock {
            synchronized(cpuPreviewLock) {
                cpuPreviews.values.forEach { NativeEngine.nativeCpuPreviewClose(it.handle) }
                cpuPreviews.clear()
            }
        }
    }

    /**
     * Interactive Develop preview path. Runs on the dedicated interactive lane with a
     * persistent C++ CpuPreview cache (optical exposure, density, and pre-filtered grain),
     * so sliding exposure, print EV, warmth, or tint never blocks behind background strips,
     * neighbor prefetches, or exports and skips redundant optical/grain recomputation.
     */
    suspend fun renderInteractivePreview(
        frame: Frame,
        edit: Edit,
        decision: Decision?,
        maxEdge: Int = 1440,
        applyCrop: Boolean = true,
    ): Bitmap? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val wn = getWorking(frame, edit)
        val sourceEdge = max(wn.nativeWidth, wn.nativeHeight)
        interactiveLane.mutex.withLock {
            currentCoroutineContext().ensureActive()
            val preview = getOrCreateCpuPreviewLocked(wn, maxEdge) ?: return@withLock null
            val crop = if (applyCrop) Framing.pixels(edit.crop, preview.width, preview.height)
            else PixelRect(0, 0, preview.width, preview.height)
            val outBmp = createOutputBitmap(crop.w, crop.h, edit)
            val ok = withStockLocked(interactiveLane, stock, edit, wn.sceneWB) { stockPtr ->
                val (controls, filter) = buildControls(
                    stock, stockPtr, edit, decision, preview.width, preview.height, sourceEdge,
                )
                NativeEngine.nativeCpuPreviewRenderToBitmap(
                    preview.handle, stockPtr, controls, edit.finish.seed.toInt(), filter,
                    crop.x, crop.y, crop.w, crop.h, outBmp, edit.scanParams(stock),
                )
            }
            if (ok) outBmp else { outBmp.recycle(); null }
        }
    }

    suspend fun renderPreview(
        frame: Frame,
        edit: Edit,
        decision: Decision?,
        maxEdge: Int = 1440,
        applyCrop: Boolean = true,
    ): Bitmap? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val wn = getWorking(frame, edit)
        val sourceEdge = max(wn.nativeWidth, wn.nativeHeight)
        val useRaster = synchronized(wn.raster) {
            if (wn.raster.isClosed) return@withContext null
            downscaleIfNeeded(wn.raster, maxEdge)
        }

        try {
            val crop = if (applyCrop) Framing.pixels(edit.crop, useRaster.width, useRaster.height)
            else PixelRect(0, 0, useRaster.width, useRaster.height)
            val outBmp = createOutputBitmap(crop.w, crop.h, edit)
            val ok = backgroundLane.mutex.withLock {
                synchronized(useRaster) {
                    if (useRaster.isClosed) false
                    else withStockLocked(backgroundLane, stock, edit, wn.sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(stock, stockPtr, edit, decision, useRaster.width, useRaster.height, sourceEdge)
                        NativeEngine.nativeRenderToBitmap(
                            stockPtr, useRaster.handle, controls, edit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h, outBmp, edit.scanParams(stock),
                        )
                    }
                }
            }
            if (ok) outBmp else { outBmp.recycle(); null }
        } finally {
            if (useRaster !== wn.raster) useRaster.close()
        }
    }

    // Development is substantially more expensive than adjusting the Scan
    // finish. Keep up to three surfaces (settled, adjusting, and strip/sample)
    // so Finish drags and strip refreshes never evict each other.
    private data class ScanSource(
        val input: NativeRaster, val edge: Int, val base: Edit, val decision: Decision?,
    )
    private val scanPlanes = LinkedHashMap<ScanSource, NativeRaster>(4, 0.75f, true)

    private suspend fun <T> withPreparedScan(
        frame: Frame, edit: Edit, decision: Decision?, maxEdge: Int,
        block: (NativeRaster, PixelRect, ScanFinish) -> T?,
    ): T? = withContext(Dispatchers.Default) {
        val stock = catalog.stocks.getOrNull(edit.index) ?: return@withContext null
        if (!stock.paper && !stock.slide && !stock.isBW) return@withContext null
        val wn = getWorking(frame, edit)
        val edge = maxEdge.coerceIn(1, workingMaxEdge)
        val key = ScanSource(wn.raster, edge, edit.copy(crop = null, scans = emptyMap()), decision)
        interactiveLane.mutex.withLock {
            currentCoroutineContext().ensureActive()
            val plane = scanPlanes[key] ?: run {
                // The source can be evicted from the working cache during
                // background contact-sheet generation. Pin it while reading.
                val prepared = synchronized(wn.raster) {
                    if (wn.raster.isClosed) return@withLock null
                    val src = downscaleIfNeeded(wn.raster, edge)
                    try {
                        withStockLocked(interactiveLane, stock, edit, wn.sceneWB) { ptr ->
                            val (controls, filter) = buildControls(
                                stock, ptr, edit, decision, src.width, src.height, max(wn.nativeWidth, wn.nativeHeight),
                            )
                            val handle = NativeEngine.nativePrepareScan(ptr, src.handle, controls, edit.finish.seed.toInt(), filter)
                            if (handle == 0L) null else NativeRaster(handle, src.width, src.height)
                        }
                    } finally {
                        if (src !== wn.raster) src.close()
                    }
                } ?: return@withLock null
                while (scanPlanes.size >= 3) scanPlanes.remove(scanPlanes.keys.first())?.close()
                scanPlanes[key] = prepared
                prepared
            }
            currentCoroutineContext().ensureActive()
            block(plane, Framing.pixels(edit.crop, plane.width, plane.height), edit.activeScan(stock))
        }
    }

    private fun finishScan(
        plane: NativeRaster, crop: PixelRect, finish: ScanFinish, clipping: Boolean = false, maskZone: Int = -1,
        stats: FloatArray? = null, scopes: FloatArray? = null,
    ): Bitmap? {
        val bitmap = Bitmap.createBitmap(crop.w, crop.h, Bitmap.Config.ARGB_8888)
        val ok = NativeEngine.nativeFinishScan(
            plane.handle, finish.params(), crop.x, crop.y, crop.w, crop.h, bitmap, clipping, maskZone, stats, scopes,
        )
        if (ok) return bitmap
        bitmap.recycle()
        return null
    }

    suspend fun renderScanPreview(
        frame: Frame, edit: Edit, decision: Decision?, maxEdge: Int = 960, clipping: Boolean = false,
        maskZone: Int = -1, includeScopes: Boolean = false,
    ): ScanPreview? = withPreparedScan(frame, edit, decision, maxEdge) { plane, crop, finish ->
        val stats = FloatArray(10)
        val scopes = if (includeScopes) FloatArray(5 * 64 + 4 * 64 * 32 + 40 * 40 + 6) else null
        val bitmap = finishScan(plane, crop, finish, clipping, maskZone, stats, scopes) ?: return@withPreparedScan null
        ScanPreview(bitmap, stats, scopes?.let(::ScanScopes))
    }

    suspend fun sampleScanNeutral(
        frame: Frame, edit: Edit, decision: Decision?, x: Float, y: Float,
    ): ScanNeutralSample? = withPreparedScan(frame, edit, decision, 1200) { plane, crop, _ ->
        val out = FloatArray(11)
        val status = NativeEngine.nativeScanBalance(plane.handle, crop.x, crop.y, crop.w, crop.h, false, x, y, out)
        val reason = when (status) {
            0 -> ""
            1 -> "Choose a larger area."
            2 -> "This patch contains invalid values."
            3 -> "Choose a brighter neutral patch."
            4 -> "Choose a patch without clipped highlights."
            else -> return@withPreparedScan null
        }
        ScanNeutralSample(status == 0, reason, out[2].toDouble(), out[3].toDouble(), out[4].toDouble(),
            out[5].toDouble(), out[6] != 0f)
    }

    suspend fun suggestScanBalance(
        frame: Frame, edit: Edit, decision: Decision?,
    ): ScanBalanceSuggestion? = withPreparedScan(frame, edit, decision, 1200) { plane, crop, _ ->
        val out = FloatArray(11)
        val status = NativeEngine.nativeScanBalance(plane.handle, crop.x, crop.y, crop.w, crop.h, true, 0f, 0f, out)
        val reason = when (status) {
            0 -> ""
            1 -> "Too few neutral areas for a reliable suggestion."
            2 -> "Mixed lighting makes a single correction unreliable."
            3 -> "Strong colored light makes a neutral correction unreliable."
            else -> return@withPreparedScan null
        }
        ScanBalanceSuggestion(status != 0, reason, out[0].toDouble(), out[1].toDouble(), out[2].toDouble(),
            out[3].toDouble(), out[4].toDouble(), out[5].toDouble())
    }

    private val detailMutex = Mutex()
    private data class DetailRegion(val source: NativeRaster, val bounds: PixelRect, val raster: NativeRaster)
    private var detailRegion: DetailRegion? = null

    suspend fun clearScanCache() {
        detailMutex.withLock {
            detailRegion?.raster?.close()
            detailRegion = null
            interactiveLane.mutex.withLock {
                scanPlanes.values.forEach { it.close() }
                scanPlanes.clear()
            }
        }
    }

    private fun readScanRegion(frame: Frame, edit: Edit, wn: WorkingNegative, region: PixelRect): NativeRaster? {
        val f = ensureCameraProfile(frame)
        return withSourceFile(f) { file ->
            val handle = if (f.isRaw(catalog)) {
                val stock = catalog.stocks.getOrNull(edit.index)
                val useHR = stock != null && edit.useHighlightRecovery(stock)
                val noiseMode = edit.rawNoiseMode(stock)
                val meta = DoubleArray(6)
                val curveArr = edit.cameraExposure(f, catalog).curve?.toDoubleArray()
                val raw = NativeEngine.nativeDecodeRawRegion(
                    file.absolutePath, if (needsDaylightGate(f, edit)) 1 else 0,
                    if (useHR) 1 else 0, noiseMode,
                    if (edit.rawBradford) 1 else 0, edit.lensShading.coerceIn(0.0, 1.0).toFloat(),
                    region.x, region.y, region.w, region.h, 0L, wn.anchor, curveArr, meta, DoubleArray(3),
                )
                if (raw == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
                raw
            } else if (f.extension == "tif" || f.extension == "tiff") {
                decodeNativeImage(f, file).use { full ->
                    if (full.width != wn.nativeWidth || full.height != wn.nativeHeight) return@withSourceFile null
                    NativeEngine.nativeCropRaster(full.handle, region.x, region.y, region.w, region.h)
                }
            } else {
                // Convert just the padded view to float RGB, not the whole JPEG.
                val full = decodeOrientedBitmap(file, maxEdge = 0) ?: return@withSourceFile null
                try {
                    if (full.width != wn.nativeWidth || full.height != wn.nativeHeight) return@withSourceFile null
                    val tile = Bitmap.createBitmap(full, region.x, region.y, region.w, region.h)
                    try {
                        NativeEngine.nativeCreateRasterFromBitmap(tile)
                    } finally {
                        if (tile !== full) tile.recycle()
                    }
                } finally {
                    full.recycle()
                }
            }
            if (handle == 0L) null else NativeRaster(handle, region.w, region.h)
        }
    }

    /** Center is normalized within the current crop. One bitmap pixel is one source pixel. */
    suspend fun renderScanDetail(
        frame: Frame, edit: Edit, decision: Decision?, x: Float, y: Float, width: Int, height: Int,
    ): Bitmap? = withContext(Dispatchers.IO) {
        if (!x.isFinite() || !y.isFinite() || width <= 0 || height <= 0) return@withContext null
        val stock = catalog.stocks.getOrNull(edit.index) ?: return@withContext null
        val wn = getWorking(frame, edit)
        val fw = wn.nativeWidth
        val fh = wn.nativeHeight
        val crop = Framing.pixels(edit.crop, fw, fh)
        val w = min(width, crop.w)
        val h = min(height, crop.h)
        val left = crop.x + (x.coerceIn(0f, 1f) * crop.w - w * 0.5).roundToInt().coerceIn(0, crop.w - w)
        val top = crop.y + (y.coerceIn(0f, 1f) * crop.h - h * 0.5).roundToInt().coerceIn(0, crop.h - h)
        val params = edit.scanParams(stock)
        val (controls, filter, margin) = backgroundLane.mutex.withLock {
            val ptr = getOrLoadBaseStockLocked(
                backgroundLane, stock, edit.paper, edit.oneLight,
                asymDir = edit.useAsymmetricDir(stock),
                twoPopGrain = edit.useTwoPopGrain(stock),
            )
            val (values, index) = buildControls(stock, ptr, edit, decision, fw, fh, max(fw, fh))
            Triple(values, index, NativeEngine.nativeScanMargin(ptr, values, params, fw, fh))
        }
        if (margin < 0) return@withContext null
        val ox = max(0, left - margin)
        val oy = max(0, top - margin)
        val region = PixelRect(ox, oy, min(fw, left + w + margin) - ox, min(fh, top + h + margin) - oy)
        detailMutex.withLock {
            val cached = detailRegion
            val tile = if (cached != null && cached.source === wn.raster && cached.bounds == region) {
                cached.raster
            } else {
                cached?.raster?.close()
                detailRegion = null
                val decoded = readScanRegion(frame, edit, wn, region) ?: return@withLock null
                detailRegion = DetailRegion(wn.raster, region, decoded)
                decoded
            }
            currentCoroutineContext().ensureActive()
            backgroundLane.mutex.withLock {
                withStockLocked(backgroundLane, stock, edit, wn.sceneWB) { ptr ->
                    val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    val ok = NativeEngine.nativeScanTile(
                        ptr, tile.handle, controls, edit.finish.seed.toInt(), filter,
                        params, ox, oy, fw, fh, left - ox, top - oy, bitmap,
                    )
                    if (ok) bitmap else { bitmap.recycle(); null }
                }
            }
        }
    }

    // Fast tile rendering for 5-up strip, stock contact sheet, or Stock Lab.
    // Runs strictly on backgroundLane so strip/thumb updates never stall interactive drags.
    suspend fun renderThumbnail(frame: Frame, edit: Edit, decision: Decision? = null, maxEdge: Int = 420): Bitmap? {
        return try {
            renderPreview(frame, edit, decision, maxEdge = maxEdge, applyCrop = true)
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            null
        }
    }

    suspend fun getOrCreateContactThumb(frame: Frame, edit: Edit): Bitmap? = withContext(Dispatchers.IO) {
        val f = ensureCameraProfile(frame)
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val scan = edit.activeScan(stock)
        val outputKey = when {
            stock.slide && edit.slideView == "lightbox" -> "|lightbox|${catalog.slideViewModel}"
            !scan.isIdentity -> "|${edit.scanStorageKey(stock)}|$scan|${catalog.scanImplementation}"
            else -> ""
        }
        val camExp = edit.cameraExposure(f, catalog)
        val lsMilli = kotlin.math.round(edit.lensShading.coerceIn(0.0, 1.0) * 1000.0).toInt()
        val exposureKey = "${edit.autoExposure}|${edit.rawExposure.wire}|${edit.rawProfileVersion}|${edit.rawBradford}|$lsMilli|${edit.inputAnchor(f, catalog)}|${camExp.curve != null}"
        val fidelityKey = "${edit.useAsymmetricDir(stock)}|${edit.useTwoPopGrain(stock)}|${edit.useHighlightRecovery(stock)}|${if (f.isRaw(catalog)) edit.rawNoiseMode(stock) else 0}"
        val key = sha256Hex("${f.id}|${stock.id}|${edit.paper}|${edit.lens?.code}|${edit.crop}|${edit.manual}|${edit.oneLight}|$exposureKey|$fidelityKey$outputKey").take(20)
        val file = File(thumbCacheDir, "$key.jpg")
        if (file.exists()) {
            BitmapFactory.decodeFile(file.absolutePath)?.let { return@withContext it }
        }
        val decision = runCatching { resolveDecision(f, edit) }.getOrNull()
        val bmp = renderThumbnail(f, edit, decision, maxEdge = 480) ?: return@withContext null
        runCatching {
            FileOutputStream(file).use { out -> bmp.compress(Bitmap.CompressFormat.JPEG, 88, out) }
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
        val wn = getWorking(frame, baseEdit)
        val small = downscaleIfNeeded(wn.raster, 360)

        try {
            val x = changes[axisKey] ?: 0.0
            val gap = min(axis.gap, floor((axis.hi - axis.lo) / (5.0 * axis.step) + 1e-8) * axis.step).coerceAtLeast(axis.step)
            val center = max(4 - ((axis.hi - x) / gap + 1e-8).toInt(), min(2, ((x - axis.lo) / gap + 1e-8).toInt()))
            val validPaper = stock.overridePaper(baseEdit.paper, catalog)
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
                val bmp = createOutputBitmap(crop.w, crop.h, baseEdit)
                val ok = backgroundLane.mutex.withLock {
                    val basePtr = getOrLoadBaseStockLocked(
                        backgroundLane, stock, validPaper, baseEdit.oneLight,
                        asymDir = baseEdit.useAsymmetricDir(stock),
                        twoPopGrain = baseEdit.useTwoPopGrain(stock),
                    )
                    val draftPtr = NativeEngine.nativeCreateDraftFrom(basePtr, file.absolutePath, draft.controlsArray, profileData)
                    if (draftPtr == 0L) false
                    else try {
                        val (controls, filter) = buildControls(stock, draftPtr, baseEdit.copy(virtual = draft), decision, small.width, small.height, max(wn.nativeWidth, wn.nativeHeight))
                        withStockOptions(stock, baseEdit, draftPtr) {
                            NativeEngine.nativeRenderToBitmap(
                                it, small.handle, controls, baseEdit.finish.seed.toInt(), filter,
                                crop.x, crop.y, crop.w, crop.h, bmp, baseEdit.scanParams(stock),
                            )
                        }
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
        val f = ensureCameraProfile(frame)
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val wn = getWorking(f, edit)
        val decision = resolveDecision(f, edit)
        val wbForRecipe = if (!edit.oneLight && stock.usesLabTiming && f.isRaw(catalog)) wn.sceneWB else null
        RecipeCodec.encode(f, edit, decision, catalog, wn.anchor, wbForRecipe)
    }

    suspend fun tryReplayRecipe(jsonText: String, frame: Frame): Edit? = withContext(Dispatchers.IO) {
        runCatching {
            val f = ensureCameraProfile(frame)
            val edit = RecipeCodec.decodeAndReplay(jsonText, f, catalog)
            if (!edit.autoExposure) return@runCatching edit
            // Check the meter for the recipe's white balance, independently of the
            // initial import mode. Reuse the cached raster for an exact match.
            val saved = edit.recipeAnchor ?: return@runCatching edit
            val probe = edit.copy(recipeAnchor = null)
            val measured = getWorking(f, probe).anchor
            require(abs(saved - measured) <= 1e-7) { "The source meter differs from this recipe." }
            if (saved == measured) probe else edit
        }.getOrNull()
    }

    suspend fun readRawFraming(frame: Frame): List<Double>? = withContext(Dispatchers.IO) {
        if (!frame.isRaw(catalog)) return@withContext null
        withSourceFile(frame) { sourceFile ->
            Framing.cameraCrop(NativeEngine.nativeReadRawFraming(sourceFile.absolutePath))
        }
    }

    private fun decodeNativeImage(frame: Frame, sourceFile: File): NativeRaster {
        if (frame.extension == "tif" || frame.extension == "tiff") {
            val dims = IntArray(2)
            val handle = NativeEngine.nativeDecodeTiff(sourceFile.absolutePath, dims)
            if (handle == 0L) throw IllegalStateException("Unsupported TIFF.")
            return NativeRaster(handle, dims[0], dims[1])
        }
        val bmp = decodeOrientedBitmap(sourceFile, maxEdge = 0)
            ?: throw IllegalStateException("Could not decode image.")
        try {
            val handle = NativeEngine.nativeCreateRasterFromBitmap(bmp)
            if (handle == 0L) throw IllegalStateException("Could not prepare raster.")
            return NativeRaster(handle, bmp.width, bmp.height)
        } finally {
            bmp.recycle()
        }
    }

    private fun readExportExifTags(sourceFile: File): Map<String, String> = runCatching {
        val src = ExifInterface(sourceFile.absolutePath)
        val keys = listOf(
            ExifInterface.TAG_DATETIME_ORIGINAL,
            ExifInterface.TAG_DATETIME_DIGITIZED,
            ExifInterface.TAG_DATETIME,
            ExifInterface.TAG_OFFSET_TIME_ORIGINAL,
            ExifInterface.TAG_OFFSET_TIME,
            ExifInterface.TAG_MAKE,
            ExifInterface.TAG_MODEL,
            ExifInterface.TAG_LENS_MAKE,
            ExifInterface.TAG_LENS_MODEL,
            ExifInterface.TAG_EXPOSURE_TIME,
            ExifInterface.TAG_F_NUMBER,
            ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY,
            ExifInterface.TAG_FOCAL_LENGTH,
            ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM,
            ExifInterface.TAG_EXPOSURE_BIAS_VALUE,
            ExifInterface.TAG_WHITE_BALANCE,
            ExifInterface.TAG_ARTIST,
            ExifInterface.TAG_COPYRIGHT,
            ExifInterface.TAG_GPS_LATITUDE,
            ExifInterface.TAG_GPS_LATITUDE_REF,
            ExifInterface.TAG_GPS_LONGITUDE,
            ExifInterface.TAG_GPS_LONGITUDE_REF,
            ExifInterface.TAG_GPS_ALTITUDE,
            ExifInterface.TAG_GPS_ALTITUDE_REF,
            ExifInterface.TAG_GPS_TIMESTAMP,
            ExifInterface.TAG_GPS_DATESTAMP,
        )
        buildMap {
            for (k in keys) {
                src.getAttribute(k)?.takeIf { it.isNotBlank() }?.let { put(k, it) }
            }
        }
    }.getOrDefault(emptyMap())

    private fun writeExportExifTags(outFile: File, tags: Map<String, String>) {
        if (tags.isEmpty()) return
        runCatching {
            val dst = ExifInterface(outFile.absolutePath)
            for ((k, v) in tags) dst.setAttribute(k, v)
            dst.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
            dst.setAttribute(ExifInterface.TAG_SOFTWARE, "Film Computer")
            dst.saveAttributes()
        }
    }

    suspend fun export(
        frame: Frame,
        edit: Edit,
        format: ExportFormat,
        includeSidecar: Boolean,
        customStem: String? = null,
        preStagedSourceFile: File? = null,
        outputEdge: Int = 0,
        quality: Int = 96,
        preserveMetadata: Boolean = true,
    ): ExportResult = withContext(Dispatchers.IO) {
        val f = ensureCameraProfile(frame)
        val stock = catalog.stocks.getOrElse(edit.index) { catalog.stocks.first() }
        val decision = resolveDecision(f, edit)
        val dg = needsDaylightGate(f, edit)
        val clampedEdge = if (outputEdge <= 0) 0 else outputEdge.coerceIn(256, 20000)
        val clampedQuality = quality.coerceIn(60, 100)

        // Decode at full native resolution
        val nativeRaster: NativeRaster
        var anchor = f.anchor
        var sceneWB: DoubleArray? = null
        var sourceExifTags: Map<String, String> = emptyMap()

        fun decodeNative(sourceFile: File): NativeRaster {
            if (preserveMetadata) sourceExifTags = readExportExifTags(sourceFile)
            return when {
                f.isRaw(catalog) -> {
                    val meta = DoubleArray(6)
                    val wb = DoubleArray(3)
                    val camExp = edit.cameraExposure(f, catalog)
                    val targetAnchor = edit.inputAnchor(f, catalog)
                    val handle = NativeEngine.nativeDecodeRaw(
                        sourceFile.absolutePath, 0, if (dg) 1 else 0,
                        if (edit.useHighlightRecovery(stock)) 1 else 0,
                        edit.rawNoiseMode(stock),
                        if (edit.rawBradford) 1 else 0, edit.lensShading.coerceIn(0.0, 1.0).toFloat(),
                        targetAnchor ?: Double.NaN, camExp.curve?.toDoubleArray(), meta, wb,
                    )
                    if (handle == 0L) throw IllegalStateException(NativeEngine.nativeRawError(meta[0].toInt()))
                    anchor = meta[5]
                    if (wb.all { it.isFinite() }) sceneWB = wb
                    NativeRaster(handle, meta[1].toInt(), meta[2].toInt())
                }
                else -> decodeNativeImage(f, sourceFile)
            }
        }

        nativeRaster = if (preStagedSourceFile != null && preStagedSourceFile.exists()) {
            decodeNative(preStagedSourceFile)
        } else {
            withSourceFile(f) { decodeNative(it) }
        }

        val stem = (customStem ?: "${frame.name} - ${edit.stockName(catalog)}").replace("/", "-")
        val outDir = File(exportCacheDir, "${System.currentTimeMillis()}_${System.nanoTime()}").apply { mkdirs() }
        val crop = Framing.pixels(edit.crop, nativeRaster.width, nativeRaster.height)

        var actualFormat = format
        var fellBack = false
        val outFile: File

        try {
            if (format == ExportFormat.PNG || format == ExportFormat.TIFF) {
                outFile = File(outDir, "$stem.${format.ext}")
                val err = backgroundLane.mutex.withLock {
                    withStockLocked(backgroundLane, stock, edit, sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(
                            stock, stockPtr, edit, decision, nativeRaster.width, nativeRaster.height,
                            max(nativeRaster.width, nativeRaster.height),
                        )
                        NativeEngine.nativeExport16Bit(
                            outFile.absolutePath, format == ExportFormat.TIFF,
                            stockPtr, nativeRaster.handle, controls, edit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h, edit.scanParams(stock), clampedEdge,
                        )
                    }
                }
                if (err != null) throw IllegalStateException(err)
                if (preserveMetadata && format == ExportFormat.PNG) writeExportExifTags(outFile, sourceExifTags)
            } else {
                val longEdge = max(crop.w, crop.h)
                val dstW: Int
                val dstH: Int
                if (clampedEdge > 0 && longEdge > clampedEdge) {
                    val ratio = clampedEdge.toDouble() / longEdge.toDouble()
                    dstW = max(1, kotlin.math.round(crop.w * ratio).toInt())
                    dstH = max(1, kotlin.math.round(crop.h * ratio).toInt())
                } else {
                    dstW = crop.w
                    dstH = crop.h
                }
                val bmp = createOutputBitmap(dstW, dstH, edit)
                try {
                    val ok = backgroundLane.mutex.withLock {
                        withStockLocked(backgroundLane, stock, edit, sceneWB) { stockPtr ->
                            val (controls, filter) = buildControls(
                                stock, stockPtr, edit, decision, nativeRaster.width, nativeRaster.height,
                                max(nativeRaster.width, nativeRaster.height),
                            )
                            NativeEngine.nativeRenderToBitmap(
                                stockPtr, nativeRaster.handle, controls, edit.finish.seed.toInt(), filter,
                                crop.x, crop.y, crop.w, crop.h, bmp, edit.scanParams(stock),
                            )
                        }
                    }
                    if (!ok) throw IllegalStateException("The print could not be developed.")

                    if (format == ExportFormat.HEIC) {
                        val heicFile = File(outDir, "$stem.heic")
                        val wroteHeic = writeHeic(bmp, heicFile, quality = clampedQuality)
                        if (wroteHeic) {
                            outFile = heicFile
                        } else {
                            Log.w(tag, "HEIC encoder unavailable; falling back to JPEG $clampedQuality%")
                            actualFormat = ExportFormat.JPEG
                            fellBack = true
                            outFile = File(outDir, "$stem.jpg")
                            FileOutputStream(outFile).use { out ->
                                bmp.compress(Bitmap.CompressFormat.JPEG, clampedQuality, out)
                            }
                        }
                    } else {
                        outFile = File(outDir, "$stem.jpg")
                        FileOutputStream(outFile).use { out ->
                            bmp.compress(Bitmap.CompressFormat.JPEG, clampedQuality, out)
                        }
                    }
                    if (preserveMetadata && actualFormat == ExportFormat.JPEG) {
                        writeExportExifTags(outFile, sourceExifTags)
                    }
                } finally {
                    bmp.recycle()
                }
            }
        } finally {
            nativeRaster.close()
        }

        val sidecar = if (includeSidecar) {
            val wbForRecipe = if (!edit.oneLight && stock.usesLabTiming && f.isRaw(catalog)) sceneWB else null
            val json = RecipeCodec.encode(f, edit, decision, catalog, anchor, wbForRecipe)
            File(outDir, "${outFile.name}.film.json").also { it.writeText(json) }
        } else null

        ExportResult(outFile, actualFormat, sidecar, fellBack)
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
        val effectiveEdit = if (isRaw) shotEdit else shotEdit.copy(oneLight = false, autoExposure = false, recipeAnchor = null)
        val dg = isRaw && (effectiveEdit.oneLight || stock.usesLabTiming)

        val nativeRaster: NativeRaster
        var anchor = 0.0
        var sceneWB: DoubleArray? = null
        var cameraMeta: CameraMeta? = null

        if (isRaw) {
            val metaInfo = readCameraMetadata(sourceFile, "dng")
            cameraMeta = metaInfo
            val profile = metaInfo.exposure
            val useProfile = !effectiveEdit.autoExposure && effectiveEdit.rawExposure == RAWExposure.CAMERA
            val targetAnchor = when {
                effectiveEdit.autoExposure -> Double.NaN
                useProfile -> profile.anchor
                else -> 0.0
            }
            val curveArr = if (useProfile && effectiveEdit.rawProfileVersion == RAWExposure.CURRENT_PROFILE_VERSION) {
                profile.curve?.toDoubleArray()
            } else null
            val meta = DoubleArray(6)
            val wb = DoubleArray(3)
            val handle = NativeEngine.nativeDecodeRaw(
                sourceFile.absolutePath, 0, if (dg) 1 else 0,
                if (effectiveEdit.useHighlightRecovery(stock)) 1 else 0,
                effectiveEdit.rawNoiseMode(stock),
                if (effectiveEdit.rawBradford) 1 else 0, effectiveEdit.lensShading.coerceIn(0.0, 1.0).toFloat(),
                targetAnchor, curveArr, meta, wb,
            )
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
        val outFile: File
        val thumb: Bitmap?
        val finalEdit: Edit
        val decision: Decision

        try {
            val cropRect = Framing.cameraShotCrop(nativeRaster.width, nativeRaster.height, shotAspect)
            finalEdit = effectiveEdit.copy(
                crop = cropRect,
                assisted = labTechEnabled,
                frozen = null,
                manual = effectiveEdit.captureOffsets(shotEv, isRaw),
            )

            decision = if (!finalEdit.assisted || stock.isDigital) {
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
            val bmp = createOutputBitmap(crop.w, crop.h, finalEdit)
            try {
                val ok = backgroundLane.mutex.withLock {
                    withStockLocked(backgroundLane, stock, finalEdit, sceneWB) { stockPtr ->
                        val (controls, filter) = buildControls(
                            stock, stockPtr, finalEdit, decision, nativeRaster.width, nativeRaster.height,
                            max(nativeRaster.width, nativeRaster.height),
                        )
                        NativeEngine.nativeRenderToBitmap(
                            stockPtr, nativeRaster.handle, controls, finalEdit.finish.seed.toInt(), filter,
                            crop.x, crop.y, crop.w, crop.h, bmp, finalEdit.scanParams(stock),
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

                val cleanStem = stem.replace("/", "-")
                if (format == ExportFormat.HEIC) {
                    val heicFile = File(outDir, "$cleanStem.heic")
                    val wroteHeic = writeHeic(bmp, heicFile, quality = 96)
                    if (wroteHeic) {
                        outFile = heicFile
                    } else {
                        Log.w(tag, "HEIC encoder unavailable; falling back to JPEG 96%")
                        actualFormat = ExportFormat.JPEG
                        fellBack = true
                        outFile = File(outDir, "$cleanStem.jpg")
                        FileOutputStream(outFile).use { out ->
                            bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                        }
                    }
                } else {
                    outFile = File(outDir, "$cleanStem.jpg")
                    FileOutputStream(outFile).use { out ->
                        bmp.compress(Bitmap.CompressFormat.JPEG, 96, out)
                    }
                }
            } finally {
                bmp.recycle()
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
                cameraEV = cameraMeta?.exposure?.legacyEV,
                cameraCurve = cameraMeta?.exposure?.curve,
                cameraModel = cameraMeta?.cameraModel,
                dngBaselineEV = cameraMeta?.dngBaselineEV,
            )
            val wbForRecipe = if (!finalEdit.oneLight && stock.usesLabTiming && isRaw) sceneWB else null
            val json = RecipeCodec.encode(ephemeralFrame, finalEdit, decision, catalog, anchor, wbForRecipe)
            File(outDir, "${outFile.name}.film.json").also { it.writeText(json) }
        } else null

        EphemeralExportResult(outFile, actualFormat, sidecar, thumb, fellBack)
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
        val trimmed = relativeSubdir.trimEnd('/')
        val selection = "(${MediaStore.MediaColumns.RELATIVE_PATH} = ? OR ${MediaStore.MediaColumns.RELATIVE_PATH} = ?) AND ${MediaStore.MediaColumns.IS_PENDING} = 0"
        val args = arrayOf("$trimmed/", trimmed)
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

    fun listGalleryMedia(relativeSubdirs: List<String>): List<GalleryMediaEntry> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || relativeSubdirs.isEmpty()) return emptyList()
        val cr = context.contentResolver
        val collection = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val pathArgs = relativeSubdirs.flatMap { dir ->
            val t = dir.trimEnd('/')
            listOf("$t/", t)
        }.distinct()
        val placeholders = pathArgs.joinToString(",") { "?" }
        val trashClause = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            " AND ${MediaStore.MediaColumns.IS_TRASHED} = 0"
        } else ""
        val selection = "${MediaStore.MediaColumns.RELATIVE_PATH} IN ($placeholders) AND ${MediaStore.MediaColumns.IS_PENDING} = 0$trashClause"
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.RELATIVE_PATH,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.MediaColumns.DATE_MODIFIED,
        )
        val out = mutableListOf<GalleryMediaEntry>()
        val seen = mutableSetOf<String>()
        runCatching {
            cr.query(
                collection,
                projection,
                selection,
                pathArgs.toTypedArray(),
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
            )?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0)
                    val name = c.getString(1) ?: continue
                    val rel = c.getString(2) ?: ""
                    if (name.startsWith(".") || name.endsWith(".json", ignoreCase = true)) continue
                    val key = "${rel.trimEnd('/')}/$name".lowercase(Locale.US)
                    if (!seen.add(key)) continue
                    val taken = if (!c.isNull(3)) c.getLong(3) else 0L
                    val modified = if (!c.isNull(4)) c.getLong(4) * 1000L else 0L
                    val dateMs = when {
                        taken > 946_684_800_000L -> taken
                        modified > 946_684_800_000L -> modified
                        else -> null
                    }
                    out += GalleryMediaEntry(
                        uri = ContentUris.withAppendedId(collection, id),
                        displayName = name,
                        relativePath = rel,
                        dateTakenMs = dateMs,
                    )
                }
            }
        }
        return out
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
