package studio.filmcomputer.android.core

import android.content.Context
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

class MaterialsManager(private val context: Context) {
    val materialsDir: File = File(context.filesDir, "Materials")

    @Volatile
    var catalog: Catalog? = null
        private set

    fun stockFile(stock: Stock, paperCode: String? = null): File {
        return File(materialsDir, "${stock.id}.fcp")
    }

    fun readAssetText(name: String): String =
        runCatching { context.assets.open("Materials/$name").bufferedReader().use { it.readText() } }
            .getOrDefault("Unavailable.")

    suspend fun ensureReady(): Catalog = withContext(Dispatchers.IO) {
        catalog?.let { return@withContext it }
        if (!materialsDir.exists()) materialsDir.mkdirs()

        val assetCatalogBytes = context.assets.open("Materials/catalog.json").use { it.readBytes() }
        val assetFiles = (context.assets.list("Materials") ?: emptyArray()).sorted()
        val expectedNames = assetFiles.toSet()

        // Fingerprint catalog.json, APK update time, and each .fcp asset's header (schema magic)
        // so binary .fcp schema upgrades (e.g. 0x46435009 -> 0x4643500A) always re-extract cleanly
        // even when catalog.json itself did not change.
        val apkUpdateMs = runCatching {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
        }.getOrDefault(0L)
        val stampInput = StringBuilder()
            .append("v2|")
            .append(apkUpdateMs)
            .append('|')
            .append(sha256Hex(assetCatalogBytes))
        val hdr = ByteArray(16)
        for (name in assetFiles) {
            stampInput.append('|').append(name)
            if (name.endsWith(".fcp")) {
                val n = runCatching {
                    context.assets.open("Materials/$name").use { input ->
                        var total = 0
                        while (total < hdr.size) {
                            val r = input.read(hdr, total, hdr.size - total)
                            if (r <= 0) break
                            total += r
                        }
                        total
                    }
                }.getOrDefault(0)
                if (n > 0) {
                    stampInput.append(':')
                    for (i in 0 until n) {
                        val b = hdr[i].toInt() and 0xFF
                        stampInput.append("0123456789abcdef"[b ushr 4])
                        stampInput.append("0123456789abcdef"[b and 0x0F])
                    }
                }
            }
        }
        val expectedStamp = sha256Hex(stampInput.toString())
        val stampFile = File(materialsDir, ".catalog.sha256")
        val upToDate = stampFile.exists() && stampFile.readText().trim() == expectedStamp

        for (name in assetFiles) {
            val dest = File(materialsDir, name)
            if (upToDate && dest.exists() && dest.length() > 0) continue
            Log.i("MaterialsManager", "Extracting $name")
            val tmp = File(materialsDir, "$name.part")
            context.assets.open("Materials/$name").use { input ->
                FileOutputStream(tmp).use { output ->
                    input.copyTo(output, bufferSize = 256 * 1024)
                }
            }
            if (!tmp.renameTo(dest)) {
                tmp.copyTo(dest, overwrite = true)
                tmp.delete()
            }
        }
        if (!upToDate) {
            // Prune obsolete .fcp files (e.g. legacy per-paper sidecars) to reclaim storage.
            materialsDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name.endsWith(".fcp") && f.name !in expectedNames) {
                    f.delete()
                }
            }
            stampFile.writeText(expectedStamp)
        }

        val parsed = parseCatalog(String(assetCatalogBytes, Charsets.UTF_8))
        catalog = parsed
        parsed
    }

    private fun parseCatalog(text: String): Catalog {
        val root = JSONObject(text)
        val lenses = root.getJSONArray("lenses").let { arr ->
            List(arr.length()) { LensFilter.fromCode(arr.getString(it))!! }
        }
        val raw = root.getJSONArray("raw").let { arr ->
            (0 until arr.length()).map { arr.getString(it).lowercase() }.toSet()
        }
        val compatible = root.getJSONArray("compatible").let { arr ->
            List(arr.length()) { arr.getString(it) }
        }
        val paperModels = mutableMapOf<String, String>()
        root.getJSONObject("paperModels").let { obj ->
            obj.keys().forEach { k -> paperModels[k] = obj.getString(k) }
        }
        val cameraProfiles = mutableMapOf<String, Double>()
        root.optJSONObject("cameraProfiles")?.let { obj ->
            obj.keys().forEach { k -> cameraProfiles[k] = obj.getDouble(k) }
        }
        val cameraCurves = mutableMapOf<String, List<Double>>()
        root.optJSONObject("cameraCurves")?.let { obj ->
            obj.keys().forEach { k -> cameraCurves[k] = parseDoubles(obj.getJSONArray(k)) }
        }
        val stocksArr = root.getJSONArray("stocks")
        val stocks = List(stocksArr.length()) { i -> parseStock(stocksArr.getJSONObject(i)) }
        return Catalog(
            stocks = stocks,
            raw = raw,
            compatible = compatible,
            lenses = lenses,
            lensModel = root.getString("lensModel"),
            balanceModel = root.getString("balanceModel"),
            paperModels = paperModels,
            inputVersion = root.getString("inputVersion"),
            transform = root.getString("transform"),
            slideViewModel = root.getString("slideViewModel"),
            scanImplementation = root.getString("scan_implementation"),
            fidelityModel = root.optString("fidelityModel", ""),
            fidelityFastModel = root.optString("fidelityFastModel", ""),
            partialHighlightModel = root.optString("partialHighlightModel", ""),
            bayerChromaCleanModel = root.optString("bayerChromaCleanModel", ""),
            opticalLabModel = root.optString("opticalLabModel", ""),
            displayOutputModel = root.optString("displayOutputModel", ""),
            enlargerBurnModel = root.optString("enlargerBurnModel", ""),
            bwModel = root.optString("bwModel", ""),
            cameraProfiles = cameraProfiles,
            cameraCurves = cameraCurves,
        )
    }

    private fun parseStock(o: JSONObject): Stock {
        val axes = if (o.has("axes") && !o.isNull("axes")) {
            val aObj = o.getJSONObject("axes")
            buildMap<String, StockAxis> {
                val iter = aObj.keys()
                while (iter.hasNext()) {
                    val k = iter.next()
                    val v = aObj.getJSONObject(k)
                    put(
                        k,
                        StockAxis(
                            label = v.getString("label"),
                            unit = v.optString("unit", ""),
                            lo = v.getDouble("lo"),
                            hi = v.getDouble("hi"),
                            origin = v.getDouble("origin"),
                            step = v.getDouble("step"),
                            gap = v.getDouble("gap"),
                        ),
                    )
                }
            }
        } else null

        val baseline = if (o.has("baseline") && !o.isNull("baseline")) {
            val b = o.getJSONObject("baseline")
            StockProfile(
                sensitivity = parseMatrix(b.getJSONArray("sensitivity")),
                dyes = parseMatrix(b.getJSONArray("dyes")),
                curves = parseMatrix(b.getJSONArray("curves")),
                base = parseDoubles(b.getJSONArray("base")),
                interaction = b.optDouble("interaction", 0.0),
            )
        } else null

        return Stock(
            id = o.getString("id"),
            name = o.getString("name"),
            family = o.getString("family"),
            model = o.getString("model"),
            fast = o.getString("fast"),
            revision = o.getString("revision"),
            defaultPaper = o.optNullableString("defaultPaper"),
            underReview = o.optBoolean("underReview", false),
            tungsten = o.optBoolean("tungsten", false),
            axes = axes,
            baseline = baseline,
            areaModel = o.optNullableString("areaModel"),
            areaRevision = o.optNullableString("areaRevision"),
            grainModel = o.optNullableString("grainModel"),
            grainRevision = o.optNullableString("grainRevision"),
            grainScale = if (o.has("grainScale") && !o.isNull("grainScale")) o.getDouble("grainScale") else null,
            lightboxMatrix = o.optJSONObject("lightbox")?.getJSONArray("matrix")?.let(::parseDoubles),
            lightboxRevision = o.optJSONObject("lightbox")?.getString("revision"),
            fidelityModel = o.optNullableString("fidelityModel"),
            fidelityFast = o.optNullableString("fidelityFast"),
            fidelityRevision = o.optNullableString("fidelityRevision"),
        )
    }

    private fun parseDoubles(arr: JSONArray): List<Double> = List(arr.length()) { arr.getDouble(it) }
    private fun parseMatrix(arr: JSONArray): List<List<Double>> = List(arr.length()) { parseDoubles(arr.getJSONArray(it)) }
    private fun JSONObject.optNullableString(key: String): String? =
        if (has(key) && !isNull(key)) getString(key) else null
}
