package studio.filmcomputer.android.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.UUID

class LibraryStore internal constructor(filesDir: File) {
    constructor(context: Context) : this(context.filesDir)

    val rootDir: File = File(filesDir, "Library").apply { mkdirs() }
    val rollsDir: File = File(rootDir, "Frames").apply { mkdirs() }
    val editsDir: File = File(rootDir, "Edits").apply { mkdirs() }
    private val indexFile: File = File(rootDir, "index.json")
    private val virtualFile: File = File(rootDir, "virtual_stocks.json")

    fun frameDir(id: String): File = File(rollsDir, id)
    fun frameFile(frame: Frame): File = File(frameDir(frame.id), frame.file)
    fun editFile(id: String): File = File(editsDir, "$id.json")
    private fun legacyEditFile(id: String): File = File(frameDir(id), "edit.json")
    fun hasEdit(id: String): Boolean = editFile(id).exists() || legacyEditFile(id).exists()

    fun readIndexJsonText(): String = if (indexFile.exists()) indexFile.readText() else "{\"picks\":[],\"rolls\":[]}"
    fun readVirtualStocksJsonText(): String = if (virtualFile.exists()) virtualFile.readText() else "[]"

    fun loadFrames(): List<Frame> {
        val dirs = rollsDir.listFiles { f -> f.isDirectory } ?: return emptyList()
        return dirs.mapNotNull { dir ->
            val meta = File(dir, "frame.json")
            if (!meta.exists()) return@mapNotNull null
            runCatching {
                val o = JSONObject(meta.readText())
                val f = Frame(
                    id = o.getString("id"),
                    name = o.getString("name"),
                    file = o.getString("file"),
                    width = o.getInt("width"),
                    height = o.getInt("height"),
                    anchor = o.getDouble("anchor"),
                    // Earlier imports used the meter even before the first edit was saved.
                    defaultAutoExposure = o.optBoolean("defaultAutoExposure", true),
                    defaultRawChromaClean = o.optBoolean("defaultRawChromaClean", false),
                    defaultRawNoiseVersion = o.optInt("defaultRawNoiseVersion", 1),
                    createdMs = o.optLong("createdMs", dir.lastModified()),
                    initialCrop = o.optJSONArray("initialCrop")?.let { a -> List(a.length()) { a.getDouble(it) } },
                    sourceUri = o.optString("sourceUri", "").ifBlank { null },
                    sourceRelativePath = o.optString("sourceRelativePath", "").ifBlank { null },
                    sourceSize = o.optLong("sourceSize", 0L),
                    cameraEV = if (o.has("cameraEV") && !o.isNull("cameraEV")) o.optDouble("cameraEV").takeIf { it.isFinite() } else null,
                    cameraCurve = o.optJSONArray("cameraCurve")?.let { a -> List(a.length()) { a.getDouble(it) } },
                    cameraModel = o.optString("cameraModel", "").ifBlank { null },
                    dngBaselineEV = if (o.has("dngBaselineEV") && !o.isNull("dngBaselineEV")) o.optDouble("dngBaselineEV").takeIf { it.isFinite() } else null,
                )
                if (f.id == dir.name && (frameFile(f).exists() || !f.sourceUri.isNullOrBlank())) f else null
            }.getOrNull()
        }.sortedByDescending { it.createdMs }
    }

    fun saveFrame(frame: Frame) {
        val dir = frameDir(frame.id).apply { mkdirs() }
        val o = JSONObject().apply {
            put("id", frame.id)
            put("name", frame.name)
            put("file", frame.file)
            put("width", frame.width)
            put("height", frame.height)
            put("anchor", frame.anchor)
            put("defaultAutoExposure", frame.defaultAutoExposure)
            if (frame.defaultRawChromaClean) {
                put("defaultRawChromaClean", true)
                if (frame.defaultRawNoiseVersion > 1) put("defaultRawNoiseVersion", frame.defaultRawNoiseVersion)
            }
            put("createdMs", frame.createdMs)
            frame.initialCrop?.let { put("initialCrop", JSONArray(it)) }
            frame.sourceUri?.let { put("sourceUri", it) }
            frame.sourceRelativePath?.let { put("sourceRelativePath", it) }
            if (frame.sourceSize > 0L) put("sourceSize", frame.sourceSize)
            frame.cameraEV?.let { put("cameraEV", it) }
            frame.cameraCurve?.let { put("cameraCurve", JSONArray(it)) }
            frame.cameraModel?.let { put("cameraModel", it) }
            frame.dngBaselineEV?.let { put("dngBaselineEV", it) }
        }
        atomicWrite(File(dir, "frame.json"), o.toString())
    }

    fun deleteFrame(id: String) {
        frameDir(id).deleteRecursively()
        editFile(id).delete()
    }

    fun loadEdit(frame: Frame, catalog: Catalog, defaultIndex: Int): Edit {
        val id = frame.id
        val primary = editFile(id)
        val f = when {
            primary.exists() -> primary
            legacyEditFile(id).exists() -> legacyEditFile(id)
            else -> return frame.initialEdit(catalog, defaultIndex)
        }
        return runCatching {
            val obj = JSONObject(f.readText())
            val isRaw = frame.isRaw(catalog)
            var edit = decodeEdit(obj, defaultIndex, frame.initialCrop, legacyAutoExposure = isRaw)
            var migrated = false
            if (isRaw && (!obj.has("rawExposure") || obj.isNull("rawExposure"))) {
                val stock = catalog.stocks.getOrNull(edit.index)
                edit = edit.migrateRawExposure(
                    isSlide = stock?.slide == true,
                    hasSavedAutoExposure = obj.has("autoExposure") && !obj.isNull("autoExposure"),
                )
                migrated = true
            }
            if (isRaw && (!obj.has("rawProfileVersion") || obj.isNull("rawProfileVersion"))) {
                edit = edit.migrateRawProfile()
                migrated = true
            }
            if (migrated) saveEdit(id, edit)
            edit
        }.getOrElse { frame.initialEdit(catalog, defaultIndex) }
    }

    fun decodeEdit(
        o: JSONObject, defaultIndex: Int = 0, initialCrop: List<Double>? = null, legacyAutoExposure: Boolean = false,
    ): Edit {
        val finObj = o.optJSONObject("finish")
        val finish = if (finObj != null) {
            Finish(
                grain = finObj.optDouble("grain", 1.0),
                halation = finObj.optDouble("halation", 1.0),
                diffusion = finObj.optDouble("diffusion", 1.0),
                gateMm = finObj.optDouble("gateMm", 36.0),
                seed = finObj.optLong("seed", 137L),
            )
        } else Finish()
        val manual = mutableMapOf<Control, Double>()
        o.optJSONObject("manual")?.let { m ->
            m.keys().forEach { k -> Control.fromId(k)?.let { manual[it] = m.getDouble(k) } }
        }
        val pins = mutableSetOf<Control>()
        o.optJSONArray("pins")?.let { a ->
            for (i in 0 until a.length()) Control.fromId(a.getString(i))?.let { pins += it }
        }
        // A damaged finish in one paper must not discard the rest of the saved edit.
        val scans = buildMap {
            o.optJSONObject("scans")?.let { saved ->
                saved.keys().forEach { key ->
                    val finish = runCatching { ScanFinish.fromJson(saved.getJSONObject(key)) }.getOrNull()
                    if (finish != null && !finish.isIdentity) put(key, finish)
                }
            }
        }
        val frozen = o.optJSONObject("frozen")?.let { d ->
            val dm = mutableMapOf<String, Double>()
            d.optJSONObject("delta")?.let { delta -> delta.keys().forEach { k -> dm[k] = delta.getDouble(k) } }
            Decision(
                delta = dm,
                reason = d.optString("reason", ""),
                status = d.optString("status", "manual"),
                source = d.optString("source", "scene"),
                gain = d.optDouble("gain", 0.0),
                risk = d.optDouble("risk", 0.0),
            )
        }
        val geometry = o.optJSONObject("geometry")?.let { g ->
            CropGeometry(
                rotate = g.optInt("rotate", 0),
                flipH = g.optBoolean("flip_h", false),
                flipV = g.optBoolean("flip_v", false),
                angle = g.optDouble("angle", 0.0),
            ).canonical()
        }
        return Edit(
            crop = o.optJSONArray("crop")?.let { a -> List(a.length()) { a.getDouble(it) } } ?: initialCrop,
            geometry = geometry,
            intent = IntentMode.fromWire(o.optString("intent", "auto")),
            subject = o.optJSONArray("subject")?.let { a -> List(a.length()) { a.getDouble(it) } },
            finish = finish,
            filter81c = o.optBoolean("filter81c", false),
            lensFilter = if (o.isNull("lensFilter")) null else LensFilter.fromCode(o.optString("lensFilter")),
            areaGrain = o.optBoolean("areaGrain", true),
            wideTIFF = o.optBoolean("wideTIFF", true),
            oneLight = o.optBoolean("oneLight", false),
            autoExposure = o.optBoolean("autoExposure", legacyAutoExposure),
            rawExposure = if (o.has("rawExposure") && !o.isNull("rawExposure")) {
                RAWExposure.fromWire(o.optString("rawExposure")) ?: RAWExposure.CAMERA
            } else RAWExposure.CAMERA,
            rawProfileVersion = if (o.has("rawProfileVersion") && !o.isNull("rawProfileVersion")) {
                o.optInt("rawProfileVersion", RAWExposure.CURRENT_PROFILE_VERSION)
                    .coerceIn(1, RAWExposure.CURRENT_PROFILE_VERSION)
            } else RAWExposure.CURRENT_PROFILE_VERSION,
            rawBradford = o.optBoolean("rawBradford", true),
            rawChromaClean = o.optBoolean("rawChromaClean", false),
            rawNoiseVersion = o.optInt("rawNoiseVersion", 1),
            lensShading = o.optDouble("lensShading", 0.0).takeIf { it.isFinite() }?.coerceIn(0.0, 1.0) ?: 0.0,
            recipeAnchor = o.optDouble("recipeAnchor").takeIf { it in -8.0..8.0 },
            paper = if (!o.has("paper") || o.isNull("paper")) null else o.getString("paper"),
            slideView = if (o.optString("slideView") == "lightbox") "lightbox" else "lab_scan",
            scans = scans,
            stockGrain = o.optBoolean("stockGrain", false),
            highlightRecovery = o.optBoolean("highlightRecovery", false),
            asymmetricDir = o.optBoolean("asymmetricDir", false),
            twoPopGrain = o.optBoolean("twoPopGrain", false),
            bayerChromaClean = o.optBoolean("bayerChromaClean", false),
            chemicalAcutance = o.optBoolean("chemicalAcutance", false),
            lensGlass = if (o.isNull("lensGlass")) null else LensGlassMode.fromWire(o.optString("lensGlass")),
            devProcess = if (o.isNull("devProcess")) null else DevProcessMode.fromWire(o.optString("devProcess")),
            sceneLight = if (o.isNull("sceneLight")) null else SceneLightPrior.fromWire(o.optString("sceneLight")),
            outputSpace = if (o.isNull("outputSpace")) null else OutputColorSpace.fromWire(o.optString("outputSpace")),
            enlargerBurn = o.optJSONObject("enlargerBurn")?.let { b ->
                EnlargerBurn(
                    gradEv = b.optDouble("grad_ev", 0.0),
                    gradY = b.optDouble("grad_y", 0.35),
                    gradFeather = b.optDouble("grad_feather", 0.25),
                    gradAngle = b.optDouble("grad_angle", 0.0),
                    radEv = b.optDouble("rad_ev", 0.0),
                    radX = b.optDouble("rad_x", 0.5),
                    radY = b.optDouble("rad_y", 0.5),
                    radRadius = b.optDouble("rad_radius", 0.30),
                    radFeather = b.optDouble("rad_feather", 0.25),
                    radInvert = b.optBoolean("rad_invert", false),
                ).takeIf { it.isActive && EnlargerBurn.valid(it) }
            },
            bwFilter = if (o.isNull("bwFilter")) null else BWContrastFilter.fromWire(o.optString("bwFilter")),
            bwGrade = if (o.has("bwGrade") && !o.isNull("bwGrade")) o.optDouble("bwGrade").takeIf { it in 0.0..5.0 } else null,
            bwTone = if (o.isNull("bwTone")) null else BWPaperTone.fromWire(o.optString("bwTone")),
            bwSplitSoft = if (o.has("bwSplitSoft") && !o.isNull("bwSplitSoft")) o.optDouble("bwSplitSoft").takeIf { it in -2.0..2.0 } else null,
            bwSplitHard = if (o.has("bwSplitHard") && !o.isNull("bwSplitHard")) o.optDouble("bwSplitHard").takeIf { it in -2.0..2.0 } else null,
            virtual = o.optJSONObject("virtual")?.let { RecipeCodec.decodeVirtualStock(it) },
            frozen = frozen,
            index = o.optInt("index", defaultIndex),
            individualStock = o.optBoolean("individualStock", false),
            assisted = o.optBoolean("assisted", true),
            manual = manual,
            pins = pins,
        )
    }

    fun encodeEdit(edit: Edit): JSONObject = JSONObject().apply {
        edit.crop?.let { put("crop", JSONArray(it)) }
        edit.geometry?.canonical()?.let { g ->
            put("geometry", JSONObject().apply {
                put("rotate", g.rotate)
                put("flip_h", g.flipH)
                put("flip_v", g.flipV)
                put("angle", g.angle)
            })
        }
        put("intent", edit.intent.wire)
        edit.subject?.let { put("subject", JSONArray(it)) }
        put("finish", JSONObject().apply {
            put("grain", edit.finish.grain)
            put("halation", edit.finish.halation)
            put("diffusion", edit.finish.diffusion)
            put("gateMm", edit.finish.gateMm)
            put("seed", edit.finish.seed)
        })
        put("filter81c", edit.filter81c)
        edit.lensFilter?.let { put("lensFilter", it.code) }
        put("areaGrain", edit.areaGrain)
        put("wideTIFF", edit.wideTIFF)
        put("oneLight", edit.oneLight)
        put("autoExposure", edit.autoExposure)
        put("rawExposure", edit.rawExposure.wire)
        put("rawProfileVersion", edit.rawProfileVersion)
        put("rawBradford", edit.rawBradford)
        if (edit.rawChromaClean) {
            put("rawChromaClean", true)
            if (edit.rawNoiseVersion > 1) put("rawNoiseVersion", edit.rawNoiseVersion)
        }
        if (edit.lensShading > 1e-4) put("lensShading", kotlin.math.round(edit.lensShading * 1000.0) / 1000.0)
        edit.recipeAnchor?.let { put("recipeAnchor", it) }
        edit.paper?.let { put("paper", it) }
        if (edit.slideView == "lightbox") put("slideView", edit.slideView)
        if (edit.scans.isNotEmpty()) {
            put("scans", JSONObject().apply {
                edit.scans.forEach { (key, finish) -> put(key, finish.toJson()) }
            })
        }
        put("stockGrain", edit.stockGrain)
        put("highlightRecovery", edit.highlightRecovery)
        put("asymmetricDir", edit.asymmetricDir)
        put("twoPopGrain", edit.twoPopGrain)
        put("bayerChromaClean", edit.bayerChromaClean)
        if (edit.chemicalAcutance) put("chemicalAcutance", true)
        edit.lensGlass?.let { put("lensGlass", it.wire) }
        edit.devProcess?.let { put("devProcess", it.wire) }
        edit.sceneLight?.let { put("sceneLight", it.wire) }
        edit.outputSpace?.let { put("outputSpace", it.wire) }
        edit.enlargerBurn?.takeIf { it.isActive }?.let { b ->
            put("enlargerBurn", JSONObject().apply {
                put("grad_ev", b.gradEv); put("grad_y", b.gradY); put("grad_feather", b.gradFeather); put("grad_angle", b.gradAngle)
                put("rad_ev", b.radEv); put("rad_x", b.radX); put("rad_y", b.radY); put("rad_radius", b.radRadius)
                put("rad_feather", b.radFeather); put("rad_invert", b.radInvert)
            })
        }
        edit.bwFilter?.let { put("bwFilter", it.wire) }
        edit.bwGrade?.let { put("bwGrade", it) }
        edit.bwTone?.let { put("bwTone", it.wire) }
        edit.bwSplitSoft?.let { put("bwSplitSoft", it) }
        edit.bwSplitHard?.let { put("bwSplitHard", it) }
        edit.virtual?.let { put("virtual", RecipeCodec.encodeVirtualStock(it)) }
        edit.frozen?.let { d ->
            put("frozen", JSONObject().apply {
                put("delta", JSONObject().apply { d.delta.forEach { (k, v) -> put(k, v) } })
                put("reason", d.reason)
                put("status", d.status)
                put("source", d.source)
                put("gain", d.gain)
                put("risk", d.risk)
            })
        }
        put("index", edit.index)
        put("individualStock", edit.individualStock)
        put("assisted", edit.assisted)
        put("manual", JSONObject().apply { edit.manual.forEach { (k, v) -> put(k.id, v) } })
        put("pins", JSONArray(edit.pins.map { it.id }))
    }

    fun saveEdit(id: String, edit: Edit) {
        editsDir.mkdirs()
        atomicWrite(editFile(id), encodeEdit(edit).toString())
        legacyEditFile(id).takeIf { it.exists() }?.delete()
    }

    fun loadIndex(availableIds: Set<String>): LibraryIndex {
        if (!indexFile.exists()) return LibraryIndex()
        val raw = runCatching {
            val o = JSONObject(indexFile.readText())
            val picks = o.optJSONArray("picks")?.let { a -> (0 until a.length()).map { a.getString(it) }.toSet() } ?: emptySet()
            val rolls = o.optJSONArray("rolls")?.let { a ->
                List(a.length()) { i ->
                    val r = a.getJSONObject(i)
                    FilmRoll(
                        id = r.optString("id", UUID.randomUUID().toString()),
                        name = r.getString("name"),
                        createdMs = r.optLong("createdMs", System.currentTimeMillis()),
                        frames = r.optJSONArray("frames")?.let { fa -> List(fa.length()) { fa.getString(it) } } ?: emptyList(),
                        recent = r.optJSONArray("recent")?.let { ra -> List(ra.length()) { ra.getString(it) } } ?: emptyList(),
                        stockId = r.optString("stockId", "negative"),
                    )
                }
            } ?: emptyList()
            LibraryIndex(rolls, picks)
        }.getOrElse { LibraryIndex() }

        val remaining = availableIds.toMutableSet()
        val reconciledRolls = raw.rolls.mapNotNull { roll ->
            val frames = roll.frames.filter { remaining.remove(it) }
            if (frames.isEmpty()) null
            else roll.copy(frames = frames, recent = roll.recent.filter { it in frames })
        }
        return LibraryIndex(reconciledRolls, raw.picks.intersect(availableIds))
    }

    fun saveIndex(index: LibraryIndex) {
        val o = JSONObject().apply {
            put("picks", JSONArray(index.picks.toList()))
            put("rolls", JSONArray(index.rolls.map { r ->
                JSONObject().apply {
                    put("id", r.id)
                    put("name", r.name)
                    put("createdMs", r.createdMs)
                    put("frames", JSONArray(r.frames))
                    put("recent", JSONArray(r.recent))
                    put("stockId", r.stockId)
                }
            }))
        }
        atomicWrite(indexFile, o.toString())
    }

    fun loadVirtualStocks(): List<VirtualStock> {
        if (!virtualFile.exists()) return emptyList()
        return runCatching {
            val arr = JSONArray(virtualFile.readText())
            List(arr.length()) { RecipeCodec.decodeVirtualStock(arr.getJSONObject(it)) }
        }.getOrDefault(emptyList())
    }

    fun saveVirtualStocks(stocks: List<VirtualStock>) {
        val arr = JSONArray(stocks.map { RecipeCodec.encodeVirtualStock(it) })
        atomicWrite(virtualFile, arr.toString())
    }

    fun sha256File(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(256 * 1024)
        FileInputStream(file).use { input ->
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun atomicWrite(target: File, content: String) {
        val tmp = File(target.parentFile, "${target.name}.tmp")
        tmp.writeText(content)
        if (!tmp.renameTo(target)) {
            tmp.copyTo(target, overwrite = true)
            tmp.delete()
        }
    }
}
