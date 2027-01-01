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
            val m = if (!stock.hasPaper && c == Control.PAPER) 0.0 else if (stock.isBW && (c == Control.WARMTH || c == Control.TINT)) 0.0 else edit.offset(c)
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
            put("material", when {
                stock.paper -> "negative"
                stock.isBW -> "bw"
                stock.slide -> "reversal"
                stock.instant -> "instant"
                else -> stock.id
            })
            if (stock.paper && stock.id != "negative") put("negative_stock", stock.id)
            if (stock.instant && stock.id != "fp100c") put("instant_stock", stock.id)
            if (stock.isBW && stock.id != "acros100") put("bw_stock", stock.id)
            if (!stock.isDigital) {
                if (edit.chemicalAcutance) put("chemical_acutance", true)
                edit.lensGlass?.let { put("lens_glass", it.wire) }
                edit.devProcess?.let { put("dev_process", it.wire) }
                edit.sceneLight?.let { put("scene_light", it.wire) }
                edit.outputSpace?.let { put("output_space", it.wire) }
                edit.activeEnlargerBurn(stock)?.let { b ->
                    put("enlarger_burn", JSONObject().apply {
                        if (abs(b.gradEv) > 1e-6) {
                            put("grad_ev", kotlin.math.round(b.gradEv * 10000.0) / 10000.0)
                            put("grad_y", kotlin.math.round(b.gradY * 10000.0) / 10000.0)
                            put("grad_feather", kotlin.math.round(b.gradFeather * 10000.0) / 10000.0)
                            if (abs(b.gradAngle) > 1e-4) put("grad_angle", kotlin.math.round(b.gradAngle * 100.0) / 100.0)
                        }
                        if (abs(b.radEv) > 1e-6) {
                            put("rad_ev", kotlin.math.round(b.radEv * 10000.0) / 10000.0)
                            put("rad_x", kotlin.math.round(b.radX * 10000.0) / 10000.0)
                            put("rad_y", kotlin.math.round(b.radY * 10000.0) / 10000.0)
                            put("rad_radius", kotlin.math.round(b.radRadius * 10000.0) / 10000.0)
                            put("rad_feather", kotlin.math.round(b.radFeather * 10000.0) / 10000.0)
                            if (b.radInvert) put("rad_invert", true)
                        }
                    })
                }
                if (stock.isBW) {
                    edit.activeBWFilter(stock)?.let { put("bw_filter", it.wire) }
                    val bg = edit.effectiveBWGrade()
                    if (abs(bg - 2.0) > 1e-4) put("bw_grade", kotlin.math.round(bg * 100.0) / 100.0)
                    edit.activeBWTone(stock)?.let { put("bw_tone", it.wire) }
                    if (edit.isBWSplitGrade(stock)) {
                        put("bw_split_soft", kotlin.math.round((edit.bwSplitSoft ?: 0.0) * 1000.0) / 1000.0)
                        put("bw_split_hard", kotlin.math.round((edit.bwSplitHard ?: 0.0) * 1000.0) / 1000.0)
                    }
                }
            } else if (stock.id == "natural") {
                edit.outputSpace?.let { put("output_space", it.wire) }
            }
            if (edit.oneLight) put("one_light", true)
            stock.overridePaper(edit.paper, catalog)?.let { put("paper", it) }
            if (frame.isRaw(catalog)) {
                put("raw_exposure", edit.rawExposure.wire)
                put("raw_profile_version", edit.rawProfileVersion)
                if (edit.rawBradford) put("raw_bradford", true)
                if (edit.rawChromaClean) {
                    put("raw_chroma_clean", true)
                    if (edit.rawNoiseVersion > 1) put("raw_noise_version", edit.rawNoiseVersion)
                }
                val ls = edit.lensShading.coerceIn(0.0, 1.0)
                if (ls > 1e-4) put("lens_shading", kotlin.math.round(ls * 1000.0) / 1000.0)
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
        val bwStock = if (!s.has("bw_stock") || s.isNull("bw_stock")) null else s.getString("bw_stock")
        val slideStock = s.optString("slide_stock", "ektachrome100")
        val stockId = when {
            material == "reversal" -> slideStock
            material == "negative" && negStock != null && negStock != "portra400" -> negStock
            material == "instant" -> instStock ?: "fp100c"
            material == "bw" -> bwStock ?: "acros100"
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
            stock.instant == (material == "instant") && stock.isBW == (material == "bw")) {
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
        val noiseVersion = if (s.has("raw_noise_version")) {
            val value = s.get("raw_noise_version")
            require(value is Number && (value.toDouble() == 1.0 || value.toDouble() == CURRENT_RAW_NOISE_VERSION.toDouble())) {
                "Unsupported RAW noise reduction version."
            }
            value.toInt()
        } else 1
        val rawBradford = isRaw && s.optBoolean("raw_bradford", false)
        val lensShading = if (isRaw && s.has("lens_shading") && !s.isNull("lens_shading")) {
            val v = s.getDouble("lens_shading")
            require(v.isFinite() && v in 0.0..1.0) { "Lens shading strength out of range." }
            v
        } else 0.0
        val chemicalAcutance = !stock.isDigital && s.optBoolean("chemical_acutance", false)
        val lensGlass = if (!stock.isDigital && s.has("lens_glass") && !s.isNull("lens_glass")) {
            requireNotNull(LensGlassMode.fromWire(s.getString("lens_glass"))) { "Unknown lens glass mode." }
        } else null
        val devProcess = if (!stock.isDigital && s.has("dev_process") && !s.isNull("dev_process")) {
            requireNotNull(DevProcessMode.fromWire(s.getString("dev_process"))) { "Unknown push/pull process." }
        } else null
        val sceneLight = if (!stock.isDigital && s.has("scene_light") && !s.isNull("scene_light")) {
            requireNotNull(SceneLightPrior.fromWire(s.getString("scene_light"))) { "Unknown scene light prior." }
        } else null
        val outputSpace = if (stock.id != "neutral" && s.has("output_space") && !s.isNull("output_space") && s.optString("output_space") != "srgb") {
            requireNotNull(OutputColorSpace.fromWire(s.getString("output_space"))) { "Unknown output color space." }
        } else null
        val enlargerBurn = if (stock.hasPaper && s.has("enlarger_burn") && !s.isNull("enlarger_burn")) {
            val bObj = s.getJSONObject("enlarger_burn")
            val b = EnlargerBurn(
                gradEv = bObj.optDouble("grad_ev", 0.0),
                gradY = bObj.optDouble("grad_y", 0.35),
                gradFeather = bObj.optDouble("grad_feather", 0.25),
                gradAngle = bObj.optDouble("grad_angle", 0.0),
                radEv = bObj.optDouble("rad_ev", 0.0),
                radX = bObj.optDouble("rad_x", 0.5),
                radY = bObj.optDouble("rad_y", 0.5),
                radRadius = bObj.optDouble("rad_radius", 0.30),
                radFeather = bObj.optDouble("rad_feather", 0.25),
                radInvert = bObj.optBoolean("rad_invert", false),
            )
            require(EnlargerBurn.valid(b)) { "Enlarger dodge/burn values are out of range." }
            if (b.isActive) b else null
        } else null
        val bwFilter = if (stock.isBW && s.has("bw_filter") && !s.isNull("bw_filter") && s.optString("bw_filter") != "bare") {
            requireNotNull(BWContrastFilter.fromWire(s.getString("bw_filter"))) { "Unknown B&W Wratten filter." }
        } else null
        val bwGrade = if (stock.isBW && s.has("bw_grade") && !s.isNull("bw_grade")) {
            val g = s.getDouble("bw_grade")
            require(g in 0.0..5.0) { "B&W paper grade must be between 0.0 and 5.0." }
            if (abs(g - 2.0) > 1e-4) g else null
        } else null
        val bwTone = if (stock.isBW && s.has("bw_tone") && !s.isNull("bw_tone") && s.optString("bw_tone") != "neutral_fb") {
            requireNotNull(BWPaperTone.fromWire(s.getString("bw_tone"))) { "Unknown B&W fiber paper tone." }
        } else null
        val hasSplit = stock.isBW && ((s.has("bw_split_soft") && !s.isNull("bw_split_soft")) || (s.has("bw_split_hard") && !s.isNull("bw_split_hard")))
        val bwSplitSoft = if (hasSplit) {
            val v = s.optDouble("bw_split_soft", 0.0)
            require(v in -2.0..2.0) { "B&W split-grade soft EV out of range." }
            v
        } else null
        val bwSplitHard = if (hasSplit) {
            val v = s.optDouble("bw_split_hard", 0.0)
            require(v in -2.0..2.0) { "B&W split-grade hard EV out of range." }
            v
        } else null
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
            rawBradford = rawBradford,
            rawChromaClean = isRaw && s.optBoolean("raw_chroma_clean", false),
            rawNoiseVersion = noiseVersion,
            lensShading = lensShading,
            recipeAnchor = null,
            paper = stock.overridePaper(paper, catalog),
            slideView = slideView,
            stockGrain = stockGrain,
            highlightRecovery = highlightRecovery,
            asymmetricDir = asymmetricDir,
            twoPopGrain = twoPopGrain,
            bayerChromaClean = bayerChromaClean,
            chemicalAcutance = chemicalAcutance,
            lensGlass = lensGlass,
            devProcess = devProcess,
            sceneLight = sceneLight,
            outputSpace = outputSpace,
            enlargerBurn = enlargerBurn,
            bwFilter = bwFilter,
            bwGrade = bwGrade,
            bwTone = bwTone,
            bwSplitSoft = bwSplitSoft,
            bwSplitHard = bwSplitHard,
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
