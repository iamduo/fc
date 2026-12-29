package studio.filmcomputer.android.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.abs

object RecipeCodec {
    private const val SCHEMA = "filmcomputer.photo.1"

    fun encode(
        frame: Frame,
        edit: Edit,
        decision: Decision,
        catalog: Catalog,
        anchorOverride: Double? = null,
        sceneWB: DoubleArray? = null,
    ): String {
        val stock = catalog.stocks[edit.index]
        val scan = edit.activeScan(stock)
        val manualObj = JSONObject()
        val suggestedObj = JSONObject()
        val resolvedObj = JSONObject()
        for (c in Control.entries) {
            manualObj.put(c.id, edit.offset(c))
            val d = decision.delta[c.id] ?: 0.0
            suggestedObj.put(c.id, d)
            val m = if (!stock.paper && c == Control.PAPER) 0.0 else edit.offset(c)
            resolvedObj.put(c.id, m + d)
        }
        val finishObj = JSONObject().apply {
            put("diffusion", edit.finish.diffusion)
            put("gate_mm", edit.finish.gateMm)
            put("grain", edit.finish.grain)
            put("halation", edit.finish.halation)
            put("seed", edit.finish.seed)
        }
        val settingsObj = JSONObject().apply {
            put("area_grain", edit.areaGrain)
            put("assist", edit.assisted)
            if (edit.useAsymmetricDir(stock)) put("asymmetric_dir", true)
            put("auto_exposure", frame.isRaw(catalog) && edit.autoExposure)
            if (edit.useBayerChromaClean(stock)) put("bayer_chroma_clean", true)
            edit.crop?.let { put("crop", JSONArray(it)) }
            edit.geometry?.canonical()?.let { g ->
                put("geometry", JSONObject().apply {
                    put("angle", g.angle)
                    put("flip_h", g.flipH)
                    put("flip_v", g.flipV)
                    put("rotate", g.rotate)
                })
            }
            put("filter_81c", edit.filter81c)
            put("finish", finishObj)
            if (edit.useHighlightRecovery(stock)) put("highlight_recovery", true)
            put("intent", edit.intent.wire)
            edit.lensFilter?.let { put("lens_filter", it.code) }
            put("locks", JSONArray(Control.entries.filter { it in edit.pins }.map { it.id }))
            put("manual", manualObj)
            put("material", if (stock.paper) "negative" else if (stock.slide) "reversal" else if (stock.instant) "instant" else stock.id)
            if (stock.paper && stock.id != "negative") put("negative_stock", stock.id)
            if (stock.instant && stock.id != "fp100c") put("instant_stock", stock.id)
            if (edit.oneLight) put("one_light", true)
            stock.overridePaper(edit.paper, catalog)?.let { put("paper", it) }
            if (frame.isRaw(catalog)) {
                put("raw_exposure", edit.rawExposure.wire)
                put("raw_profile_version", edit.rawProfileVersion)
            }
            put("slide_stock", if (stock.slide) stock.id else "ektachrome100")
            if (stock.slide && edit.slideView == "lightbox") put("slide_view", "lightbox")
            put("stock_grain", edit.stockGrain)
            edit.subject?.let { put("subject", JSONArray(it)) }
            if (edit.useTwoPopGrain(stock)) put("two_pop_grain", true)
            edit.virtual?.let { put("virtual", encodeVirtualStock(it)) }
            put("wide_tiff", edit.wideTIFF)
        }
        val decisionObj = JSONObject().apply {
            put("gain", decision.gain)
            put("reason", decision.reason)
            put("risk", decision.risk)
            put("status", decision.status)
            put("subject_source", decision.source)
        }
        val root = JSONObject().apply {
            put("anchor_ev", anchorOverride ?: edit.inputAnchor(frame, catalog) ?: frame.anchor)
            put("evidence", JSONObject().put("decision", decisionObj))
            put("input_version", catalog.inputVersion)
            put("platform", "android")
            put("renderer_sha256", edit.model(stock, catalog, sceneWB))
            put("resolved", resolvedObj)
            if (sceneWB != null && sceneWB.size == 3 && sceneWB.all { it.isFinite() }) {
                put("scene_wb", JSONArray(sceneWB.toList()))
            }
            if (scan.isIdentity) {
                put("schema", SCHEMA)
            } else {
                require(catalog.scanImplementation.isNotBlank()) { "Finish materials are unavailable." }
                put("schema", ScanFinish.schemaV2)
                put("scan", JSONObject().apply {
                    put("version", ScanFinish.scanVersion)
                    put("output", edit.scanOutputId(stock))
                    put("implementation_sha256", catalog.scanImplementation)
                    put("tone", scan.toJson(ScanControl.toneFields))
                    put("color", scan.toJson(ScanControl.colorFields))
                    put("detail", scan.toJson(ScanControl.detailFields))
                })
            }
            put("settings", settingsObj)
            put("source_sha256", frame.id)
            put("stock_revision", edit.revision(stock, catalog, sceneWB))
            put("suggested", suggestedObj)
        }
        return toSortedPrettyJson(root, 0)
    }

    fun decodeAndReplay(
        jsonText: String,
        frame: Frame,
        catalog: Catalog,
    ): Edit {
        val root = JSONObject(jsonText)
        val sourceHash = root.optString("source_sha256")
        require(sourceHash == frame.id) { "Open the original that belongs to this recipe." }
        val schema = root.optString("schema")
        val inputVersion = root.optString("input_version")
        val anchorEv = root.getDouble("anchor_ev")
        val s = root.getJSONObject("settings")
        val isRaw = frame.isRaw(catalog)
        // Older RAW recipes always used automatic metering. Before Camera Exposure,
        // disabling Auto always meant Linear RAW, and unversioned sidecars used v1.
        val autoExposure = isRaw && (!s.has("auto_exposure") || s.getBoolean("auto_exposure"))
        val rawExposure = if (!s.has("raw_exposure") || s.isNull("raw_exposure")) {
            RAWExposure.LINEAR
        } else {
            requireNotNull(RAWExposure.fromWire(s.getString("raw_exposure"))) {
                "Unknown RAW exposure mode."
            }
        }
        val rawProfileVersion = if (!s.has("raw_profile_version") || s.isNull("raw_profile_version")) {
            1
        } else {
            s.getInt("raw_profile_version")
        }
        val camera = isRaw && rawExposure == RAWExposure.CAMERA
        require(rawProfileVersion in 1..RAWExposure.CURRENT_PROFILE_VERSION &&
            anchorEv in -8.0..8.0 && (autoExposure || camera || anchorEv == 0.0)) {
            "The RAW exposure in this recipe is inconsistent."
        }
        val oneLight = s.optBoolean("one_light", false)
        require(!oneLight || isRaw) { "One-light mode requires a RAW photograph." }

        val material = s.getString("material")
        val negStock = if (!s.has("negative_stock") || s.isNull("negative_stock")) null else s.getString("negative_stock")
        val instStock = if (!s.has("instant_stock") || s.isNull("instant_stock")) null else s.getString("instant_stock")
        val slideStock = s.optString("slide_stock", "ektachrome100")
        val stockId = when {
            material == "reversal" -> slideStock
            material == "negative" && negStock != null && negStock != "portra400" -> negStock
            material == "instant" -> instStock ?: "fp100c"
            else -> material
        }

        val index = catalog.stocks.indexOfFirst { it.id == stockId }
        require((schema == SCHEMA || schema == ScanFinish.schemaV2) &&
            inputVersion == catalog.inputVersion && index >= 0) {
            "The source meter or film revision differs from this recipe."
        }
        require(schema != SCHEMA || root.isNull("scan")) { "Finish requires a filmcomputer.photo.2 recipe." }
        val stock = catalog.stocks[index]
        require(stock.paper == (material == "negative") && stock.slide == (material == "reversal") &&
            stock.instant == (material == "instant")) {
            "The source meter or film revision differs from this recipe."
        }
        val virtual = if (s.has("virtual") && !s.isNull("virtual")) decodeVirtualStock(s.getJSONObject("virtual")) else null
        require(virtual == null || virtual.validFor(stock, catalog)) {
            "The Stock Lab profile in this recipe is incompatible."
        }

        val filter81c = s.optBoolean("filter_81c", false)
        val lensFilter = if (s.isNull("lens_filter")) null else LensFilter.fromCode(s.optString("lens_filter"))
        require(lensFilter != LensFilter.WARM && (!filter81c || lensFilter == null)) {
            "The settings in this recipe are inconsistent."
        }

        val fObj = s.getJSONObject("finish")
        val finish = Finish(
            grain = fObj.getDouble("grain"),
            halation = fObj.getDouble("halation"),
            diffusion = fObj.getDouble("diffusion"),
            gateMm = fObj.getDouble("gate_mm"),
            seed = fObj.optLong("seed", 137L),
        )
        require(finish.gateMm in 8.0..200.0 && finish.grain in 0.0..2.0 &&
            finish.halation in 0.0..2.0 && finish.diffusion in 0.0..2.0) {
            "Finish parameters are out of range."
        }

        val crop = s.optDoubleList("crop")
        require(crop == null || Framing.valid(crop)) { "Invalid crop rectangle." }
        val geometry = if (s.has("geometry") && !s.isNull("geometry")) {
            val gObj = s.getJSONObject("geometry")
            val parsed = CropGeometry(
                rotate = gObj.optInt("rotate", 0),
                flipH = gObj.optBoolean("flip_h", false),
                flipV = gObj.optBoolean("flip_v", false),
                angle = gObj.optDouble("angle", 0.0),
            )
            require(CropGeometry.valid(parsed)) { "Invalid crop geometry." }
            parsed.canonical()
        } else null
        val subject = s.optDoubleList("subject")
        require(subject == null || Framing.valid(subject)) { "Invalid subject box." }
        val sceneWB = root.optDoubleList("scene_wb")?.let {
            require(it.size == 3 && it.all { v -> v.isFinite() && v in 0.05..10.0 }) { "Invalid scene_wb." }
            it.toDoubleArray()
        }
        val paper = if (!s.has("paper") || s.isNull("paper")) null else s.getString("paper")
        require(paper == null || catalog.paperModels.containsKey(paper)) { "Unknown print paper." }
        val slideView = if (s.isNull("slide_view")) "lab_scan" else s.getString("slide_view")
        require(slideView == "lab_scan" || (slideView == "lightbox" && stock.slide)) {
            "Invalid slide view."
        }

        val stockGrain = s.optBoolean("stock_grain", false)
        val areaGrain = if (s.has("area_grain") && !s.isNull("area_grain")) s.getBoolean("area_grain")
        else (stockGrain && virtual == null)
        val highlightRecovery = s.optBoolean("highlight_recovery", false)
        val asymmetricDir = s.optBoolean("asymmetric_dir", false)
        val twoPopGrain = s.optBoolean("two_pop_grain", false)
        val bayerChromaClean = s.optBoolean("bayer_chroma_clean", false)
        val assist = s.optBoolean("assist", true)
        val intent = IntentMode.fromWire(s.optString("intent", "auto"))

        val pins = mutableSetOf<Control>()
        val locksArr = s.optJSONArray("locks")
        if (locksArr != null) {
            for (i in 0 until locksArr.length()) {
                val c = Control.fromId(locksArr.getString(i))
                    ?: throw IllegalArgumentException("Unknown lock axis.")
                pins += c
            }
        }

        val manualObj = s.getJSONObject("manual")
        val suggestedObj = root.getJSONObject("suggested")
        val resolvedObj = root.getJSONObject("resolved")
        val manualMap = mutableMapOf<Control, Double>()
        val deltaMap = mutableMapOf<String, Double>()
        for (c in Control.entries) {
            val m = manualObj.optDouble(c.id, 0.0)
            val d = suggestedObj.getDouble(c.id)
            val t = resolvedObj.getDouble(c.id)
            require(abs(m) <= c.recipeMaxManual && abs(d) <= c.recipeMaxDelta) { "Control out of range." }
            val activeManual = if (c in stock.controls) m else 0.0
            require(abs(t - (activeManual + d)) < 1e-10) { "Resolved values do not match manual + suggested." }
            manualMap[c] = m
            deltaMap[c.id] = d
        }

        val dObj = root.getJSONObject("evidence").getJSONObject("decision")
        val frozen = Decision(
            delta = deltaMap,
            reason = dObj.optString("reason", ""),
            status = dObj.optString("status", "manual"),
            source = dObj.optString("subject_source", "scene"),
            gain = dObj.optDouble("gain", 0.0),
            risk = dObj.optDouble("risk", 0.0),
        )

        var edit = Edit(
            crop = crop,
            geometry = geometry,
            intent = intent,
            subject = subject,
            finish = finish,
            filter81c = filter81c,
            lensFilter = lensFilter,
            areaGrain = areaGrain,
            wideTIFF = s.optBoolean("wide_tiff", false),
            oneLight = oneLight,
            autoExposure = autoExposure,
            rawExposure = rawExposure,
            rawProfileVersion = rawProfileVersion,
            recipeAnchor = null,
            paper = stock.overridePaper(paper, catalog),
            slideView = slideView,
            stockGrain = stockGrain,
            highlightRecovery = highlightRecovery,
            asymmetricDir = asymmetricDir,
            twoPopGrain = twoPopGrain,
            bayerChromaClean = bayerChromaClean,
            virtual = virtual,
            frozen = frozen,
            index = index,
            assisted = assist,
            manual = manualMap,
            pins = pins,
        )

        // The curve replaces gain entirely. Only a scalar profile or meter
        // reading can carry the small rounding difference between platforms.
        val tolerance = if (edit.cameraExposure(frame, catalog).curve == null) 1e-7 else 0.0
        val expectedAnchor = edit.inputAnchor(frame, catalog)
        require(expectedAnchor == null || abs(anchorEv - expectedAnchor) <= tolerance) {
            "The source meter differs from this recipe."
        }
        if (autoExposure || camera) {
            edit = edit.copy(recipeAnchor = anchorEv)
        }

        val expectedModel = edit.model(stock, catalog, sceneWB)
        val expectedRev = edit.revision(stock, catalog, sceneWB)
        require(expectedModel == root.optString("renderer_sha256") && expectedRev == root.optString("stock_revision")) {
            "The source meter or film revision differs from this recipe."
        }
        if (schema == SCHEMA) return edit
        require(edit.supportsScan(stock)) { "Finish is unavailable for this material or viewing mode." }
        val block = requireNotNull(root.optJSONObject("scan")) { "Missing Finish settings in the recipe." }
        val finishScan = decodeScan(block, edit.scanOutputId(stock), catalog.scanImplementation)
        return edit.withScan(stock, finishScan)
    }

    private fun decodeScan(block: JSONObject, output: String, implementation: String): ScanFinish {
        require(block.length() == 6 &&
            (block.opt("version") as? Number)?.toDouble() == ScanFinish.scanVersion.toDouble() &&
            block.opt("output") == output && implementation.isNotBlank() &&
            block.opt("implementation_sha256") == implementation) {
            "The Finish version, output or implementation differs from this recipe."
        }
        val values = JSONObject()
        fun readGroup(key: String, controls: List<ScanControl>) {
            val section = block.optJSONObject(key)
            require(section != null && section.length() == controls.size && controls.all { section.has(it.id) }) {
                "Invalid Finish $key controls."
            }
            controls.forEach { values.put(it.id, section.get(it.id)) }
        }
        readGroup("tone", ScanControl.toneFields)
        readGroup("color", ScanControl.colorFields)
        readGroup("detail", ScanControl.detailFields)
        return ScanFinish.fromJson(values)
    }

    fun encodeVirtualStock(v: VirtualStock): JSONObject = JSONObject().apply {
        put("changes", JSONObject().apply { v.changes.forEach { (k, d) -> put(k, d) } })
        put("name", v.name)
        put("parent", v.parent)
        put("renderer", v.renderer)
        put("revision", v.revision)
        put("transform", v.transform)
    }

    fun decodeVirtualStock(o: JSONObject): VirtualStock {
        val chObj = o.getJSONObject("changes")
        val changes = mutableMapOf<String, Double>()
        val keys = chObj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            changes[k] = chObj.getDouble(k)
        }
        return VirtualStock(
            name = o.getString("name"),
            parent = o.getString("parent"),
            revision = o.getString("revision"),
            renderer = o.getString("renderer"),
            transform = o.getString("transform"),
            changes = changes,
        )
    }

    private fun JSONObject.optDoubleList(key: String): List<Double>? {
        if (!has(key) || isNull(key)) return null
        val arr = optJSONArray(key) ?: return null
        return List(arr.length()) { arr.getDouble(it) }
    }

    private fun toSortedPrettyJson(value: Any?, indent: Int): String {
        val pad = "  ".repeat(indent)
        val childPad = "  ".repeat(indent + 1)
        return when (value) {
            null, JSONObject.NULL -> "null"
            is JSONObject -> {
                val keys = value.keys().asSequence().sorted().toList()
                if (keys.isEmpty()) "{}"
                else buildString {
                    append("{\n")
                    keys.forEachIndexed { idx, k ->
                        append(childPad).append(JSONObject.quote(k)).append(": ")
                        append(toSortedPrettyJson(value.get(k), indent + 1))
                        if (idx + 1 < keys.size) append(",")
                        append("\n")
                    }
                    append(pad).append("}")
                }
            }
            is JSONArray -> {
                if (value.length() == 0) "[]"
                else buildString {
                    append("[\n")
                    for (i in 0 until value.length()) {
                        append(childPad).append(toSortedPrettyJson(value.get(i), indent + 1))
                        if (i + 1 < value.length()) append(",")
                        append("\n")
                    }
                    append(pad).append("]")
                }
            }
            is String -> JSONObject.quote(value)
            is Double -> if (value % 1.0 == 0.0 && abs(value) < 1e15) {
                String.format(Locale.US, "%.0f", value)
            } else value.toString()
            else -> value.toString()
        }
    }
}
