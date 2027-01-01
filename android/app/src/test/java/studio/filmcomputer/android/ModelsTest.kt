package studio.filmcomputer.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import studio.filmcomputer.android.core.CameraAspect
import studio.filmcomputer.android.core.CameraExposure
import studio.filmcomputer.android.core.CameraShotFilename
import studio.filmcomputer.android.core.CaptureCombo
import studio.filmcomputer.android.core.Catalog
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.Framing
import studio.filmcomputer.android.core.LibraryStore
import studio.filmcomputer.android.core.MeterCacheKey
import studio.filmcomputer.android.core.BWContrastFilter
import studio.filmcomputer.android.core.BWPaperTone
import studio.filmcomputer.android.core.DevProcessMode
import studio.filmcomputer.android.core.EnlargerBurn
import studio.filmcomputer.android.core.LensGlassMode
import studio.filmcomputer.android.core.OutputColorSpace
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.SceneLightPrior
import studio.filmcomputer.android.core.RAWExposure
import studio.filmcomputer.android.core.RecipeCodec
import studio.filmcomputer.android.core.Stock
import studio.filmcomputer.android.core.UnderReviewCategory
import studio.filmcomputer.android.core.VirtualStock
import org.json.JSONObject
import kotlin.math.abs

class ModelsTest {
    @Test
    fun rawImportsUseCameraExposureAndCorrectionsAreIndependent() {
        val catalog = Catalog(
            stocks = emptyList(),
            raw = setOf("dng", "3fr", "rw2"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "",
            balanceModel = "",
            paperModels = emptyMap(),
            inputVersion = "",
            transform = "",
            cameraProfiles = mapOf(
                "3fr/hasselblad/x2d 100c" to 2.0,
                "rw2/panasonic/dc-g9" to 2.5,
                "dng/samsung/sm-s928n" to 1.75,
            ),
            cameraCurves = mapOf(
                "3fr/hasselblad/x2d 100c" to listOf(5.84484541, 0.04684022),
            ),
        )

        // DNG signed BaselineExposure and camera profile resolution
        assertEquals(1.75, CameraExposure.resolve("DNG", "samsung/SM-S928N", 0.0, catalog).anchor, 1e-9)
        assertEquals(2.25, CameraExposure.resolve("DNG", "samsung/SM-S928N", 0.5, catalog).anchor, 1e-9)
        assertEquals(1.75, CameraExposure.resolve("DNG", "google/Pixel 9", 1.75, catalog).anchor, 1e-9)
        assertEquals(-0.33, CameraExposure.resolve("dng", "leica/q", -0.33, catalog).anchor, 1e-9)
        assertEquals(0.0, CameraExposure.resolve("dng", "google/Pixel 9", 12.0, catalog).anchor, 1e-9)

        // Profiled camera curve (v2) vs scalar gain
        val x2dProfile = CameraExposure.resolve("3FR", "Hasselblad/X2D 100C", 0.0, catalog)
        assertEquals(2.0, x2dProfile.legacyEV, 1e-9)
        assertEquals(listOf(5.84484541, 0.04684022), x2dProfile.curve)
        assertEquals(0.0, x2dProfile.anchor, 1e-9)
        val g9Profile = CameraExposure.resolve("rw2", "Panasonic/DC-G9", 0.0, catalog)
        assertEquals(2.5, g9Profile.anchor, 1e-9)
        assertNull(g9Profile.curve)

        val dng = Frame("id", "name", "original.DNG", 256, 192, 1.5, 0L, cameraEV = 1.5)
        val fresh = dng.freshEdit(catalog)
        assertEquals(fresh, dng.initialEdit(catalog, 0))
        assertFalse(fresh.autoExposure)
        assertEquals(RAWExposure.CAMERA, fresh.rawExposure)
        assertEquals(RAWExposure.CURRENT_PROFILE_VERSION, fresh.rawProfileVersion)
        assertFalse(fresh.assisted)
        assertEquals(1.5, fresh.inputAnchor(dng, catalog))
        assertEquals(0.0, fresh.selectRawExposure(RAWExposure.LINEAR).inputAnchor(dng, catalog))
        assertTrue(dng.copy(file = "original.jpg").freshEdit(catalog).assisted)
        assertEquals(1.5, fresh.copy(assisted = true).inputAnchor(dng, catalog))

        val metered = fresh.withAutoExposure(true)
        assertNull(metered.inputAnchor(dng, catalog))
        assertFalse(metered.assisted)
        val replayed = metered.copy(recipeAnchor = 6.0, frozen = Decision())
        assertEquals(6.0, replayed.inputAnchor(dng, catalog))
        assertEquals(fresh, replayed.withAutoExposure(false))

        // Reset exposure restores Camera Exposure, 0 EV, Auto off, preserving other edits
        val dirty = fresh.copy(
            rawExposure = RAWExposure.LINEAR,
            rawProfileVersion = 1,
            autoExposure = true,
            manual = mapOf(Control.EXPOSURE to 1.25, Control.WARMTH to 0.2),
            recipeAnchor = 3.0,
        )
        val reset = dirty.resetRawExposure()
        assertEquals(RAWExposure.CAMERA, reset.rawExposure)
        assertEquals(RAWExposure.CURRENT_PROFILE_VERSION, reset.rawProfileVersion)
        assertFalse(reset.autoExposure)
        assertEquals(0.0, reset.offset(Control.EXPOSURE), 1e-9)
        assertEquals(0.2, reset.offset(Control.WARMTH), 1e-9)
        assertNull(reset.recipeAnchor)

        // Profile migration preserves manual edits at v1 and upgrades untouched edits to v2
        val x2d = Frame(
            "x2d", "shot", "original.3FR", 256, 192, 0.0, 0L,
            cameraEV = x2dProfile.legacyEV, cameraCurve = x2dProfile.curve,
        )
        assertEquals(0.0, fresh.inputAnchor(x2d, catalog))
        assertNotNull(fresh.cameraExposure(x2d, catalog).curve)
        assertEquals(2.0, fresh.copy(rawProfileVersion = 1).inputAnchor(x2d, catalog))
        assertNull(fresh.copy(rawProfileVersion = 1).cameraExposure(x2d, catalog).curve)
        assertEquals(2, fresh.migrateRawProfile().rawProfileVersion)
        assertEquals(1, fresh.copy(manual = mapOf(Control.EXPOSURE to 0.5)).migrateRawProfile().rawProfileVersion)
    }

    @Test
    fun cameraExposureRecipeRoundTripAndLegacyReplay() {
        val stock = Stock(
            id = "negative", name = "Portra 400", family = "Negative",
            model = "m-neg", fast = "f-neg", revision = "neg-v1",
            defaultPaper = "endura", axes = null, baseline = null,
            areaModel = "m-neg", areaRevision = "neg-v1",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val catalog = Catalog(
            stocks = listOf(stock),
            raw = setOf("dng", "3fr"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = mapOf("endura" to "pm-endura"),
            inputVersion = "iv1",
            transform = "tr1",
            cameraProfiles = mapOf("3fr/hasselblad/x2d 100c" to 2.0),
            cameraCurves = mapOf("3fr/hasselblad/x2d 100c" to listOf(5.84484541, 0.04684022)),
        )

        // DNG with BaselineExposure +1.5 EV round-trips under Camera Exposure and Linear RAW
        val dng = Frame("dng-id", "shot", "original.dng", 4000, 3000, 1.5, 0L, cameraEV = 1.5)
        val camEdit = dng.freshEdit(catalog, 0)
        val camJson = RecipeCodec.encode(dng, camEdit, Decision(), catalog, anchorOverride = 1.5)
        val camObj = JSONObject(camJson)
        assertEquals(1.5, camObj.getDouble("anchor_ev"), 1e-9)
        assertEquals("camera", camObj.getJSONObject("settings").getString("raw_exposure"))
        assertEquals(2, camObj.getJSONObject("settings").getInt("raw_profile_version"))
        val camReplay = RecipeCodec.decodeAndReplay(camJson, dng, catalog)
        assertEquals(RAWExposure.CAMERA, camReplay.rawExposure)
        assertEquals(2, camReplay.rawProfileVersion)
        assertFalse(camReplay.autoExposure)
        assertEquals(1.5, camReplay.inputAnchor(dng, catalog))

        // Legacy recipe omitting raw_exposure with auto_exposure=false replays as Linear RAW
        val linearJson = RecipeCodec.encode(
            dng, camEdit.selectRawExposure(RAWExposure.LINEAR), Decision(), catalog, anchorOverride = 0.0,
        )
        val legacyLinearObj = JSONObject(linearJson)
        legacyLinearObj.getJSONObject("settings").remove("raw_exposure")
        legacyLinearObj.getJSONObject("settings").remove("raw_profile_version")
        val legacyLinearReplay = RecipeCodec.decodeAndReplay(legacyLinearObj.toString(), dng, catalog)
        assertEquals(RAWExposure.LINEAR, legacyLinearReplay.rawExposure)
        assertEquals(1, legacyLinearReplay.rawProfileVersion)
        assertEquals(0.0, legacyLinearReplay.inputAnchor(dng, catalog))

        // X2D v1 recipe (scalar +2.0 EV) vs v2 recipe (tone curve, 0 EV anchor)
        val x2d = Frame(
            "x2d-id", "shot", "original.3fr", 4000, 3000, 0.0, 0L,
            cameraEV = 2.0, cameraCurve = listOf(5.84484541, 0.04684022),
        )
        val v2Json = RecipeCodec.encode(x2d, x2d.freshEdit(catalog, 0), Decision(), catalog, anchorOverride = 0.0)
        val v2Replay = RecipeCodec.decodeAndReplay(v2Json, x2d, catalog)
        assertEquals(2, v2Replay.rawProfileVersion)
        assertNotNull(v2Replay.cameraExposure(x2d, catalog).curve)
        assertEquals(0.0, v2Replay.inputAnchor(x2d, catalog))

        val v1Json = RecipeCodec.encode(
            x2d, x2d.freshEdit(catalog, 0).copy(rawProfileVersion = 1), Decision(), catalog, anchorOverride = 2.0,
        )
        val v1Replay = RecipeCodec.decodeAndReplay(v1Json, x2d, catalog)
        assertEquals(1, v1Replay.rawProfileVersion)
        assertNull(v1Replay.cameraExposure(x2d, catalog).curve)
        assertEquals(2.0, v1Replay.inputAnchor(x2d, catalog))
    }

    @Test
    fun cameraDialIsAlreadyInTheUncorrectedDng() {
        val shot = Edit()
        assertTrue(shot.captureOffsets(-1f, isRaw = true).isEmpty())
        assertEquals(-1.0, shot.withAutoExposure(true).captureOffsets(-1f, isRaw = true)[Control.EXPOSURE])
        assertEquals(-1.0, shot.captureOffsets(-1f, isRaw = false)[Control.EXPOSURE])
    }

    @Test
    fun framing65x24On4x3Landscape() {
        val crop = Framing.cropForAspect(4000, 3000, CameraAspect.XPAN_65_24.ratio)
        assertNotNull(crop)
        val px = Framing.pixels(crop, 4000, 3000)
        assertEquals(4000, px.w)
        val actualRatio = px.w.toDouble() / px.h.toDouble()
        assertTrue("Expected ~2.708, got $actualRatio", abs(actualRatio - 65.0 / 24.0) < 0.01)
    }

    @Test
    fun framing4x3On4x3IsFull() {
        val crop = Framing.cropForAspect(4000, 3000, CameraAspect.FOUR_THREE.ratio)
        assertNull(crop)
    }

    @Test
    fun framing65x24On4x3PortraitIsHorizontalStrip() {
        val crop = Framing.cropForAspect(3000, 4000, CameraAspect.XPAN_65_24.ratio)
        assertNotNull(crop)
        val px = Framing.pixels(crop, 3000, 4000)
        assertEquals(3000, px.w)
        assertTrue(px.h < px.w)
    }

    @Test
    fun controlSlidingWindowMatchesIPad() {
        val stops0 = Control.EXPOSURE.stops(0.0, 0.0)
        assertEquals(listOf(-1.0, -0.5, 0.0, 0.5, 1.0), stops0)
        val shifted = Control.EXPOSURE.alignCenter(0.0, 1.0)
        assertEquals(0.5, shifted, 1e-9)
        val stopsShifted = Control.EXPOSURE.stops(shifted, 1.0)
        assertEquals(listOf(-0.5, 0.0, 0.5, 1.0, 1.5), stopsShifted)
    }

    @Test
    fun virtualStockFingerprintDeterministic() {
        val vs1 = VirtualStock("Test", "negative", "r1", "rend", "t1", mapOf("r.contrast" to 10.0, "b.peak" to -5.5))
        val vs2 = VirtualStock("Test", "negative", "r1", "rend", "t1", mapOf("b.peak" to -5.5, "r.contrast" to 10.0))
        assertEquals(vs1.fingerprint, vs2.fingerprint)
        assertEquals(64, vs1.fingerprint.length)
    }

    @Test
    fun captureComboHeicOnlyDiscardsRaw() {
        assertFalse(CaptureCombo.HEIC_ONLY.keepRaw)
        assertTrue(CaptureCombo.HEIC_ONLY.saveCompanion)
        assertTrue(CaptureCombo.HEIC_ONLY.preferHeic)
        assertEquals("HEIC", CaptureCombo.HEIC_ONLY.shortLabel)

        assertTrue(CaptureCombo.RAW_HEIC.keepRaw)
        assertTrue(CaptureCombo.RAW_HEIC.saveCompanion)
        assertTrue(CaptureCombo.RAW_HEIC.preferHeic)

        assertTrue(CaptureCombo.RAW_JPEG.keepRaw)
        assertTrue(CaptureCombo.RAW_JPEG.saveCompanion)
        assertFalse(CaptureCombo.RAW_JPEG.preferHeic)

        assertTrue(CaptureCombo.RAW_ONLY.keepRaw)
        assertFalse(CaptureCombo.RAW_ONLY.saveCompanion)
    }

    @Test
    fun cameraShotCropMatchesViewfinderOrientation() {
        val xpanPortrait = Framing.cameraShotCrop(3000, 4000, CameraAspect.XPAN_65_24)
        assertNotNull(xpanPortrait)
        val xpanPx = Framing.pixels(xpanPortrait, 3000, 4000)
        assertEquals(3000, xpanPx.w)
        assertTrue(xpanPx.h < xpanPx.w)

        assertNull(Framing.cameraShotCrop(3000, 4000, CameraAspect.FOUR_THREE))
        val threeTwoPortrait = Framing.cameraShotCrop(3000, 4000, CameraAspect.THREE_TWO)
        assertNotNull(threeTwoPortrait)
        val px32 = Framing.pixels(threeTwoPortrait, 3000, 4000)
        assertEquals(4000, px32.h)
        assertTrue(px32.w < px32.h)
    }

    @Test
    fun stockNativeOutputsInstantFamilyAndRecipeRoundTrip() {
        val paperModels = mapOf(
            "endura" to "pm-endura",
            "crystal_archive" to "pm-ca",
            "kodak_2383" to "pm-2383",
            "lab_scan_m" to "pm-scan",
        )
        fun stock(id: String, name: String, family: String, defPaper: String? = null) = Stock(
            id = id, name = name, family = family,
            model = "m-$id", fast = "f-$id", revision = "$id-v1",
            defaultPaper = defPaper,
            axes = null, baseline = null,
            areaModel = "m-$id", areaRevision = "$id-v1",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val catalog = Catalog(
            stocks = listOf(
                stock("negative", "Portra 400", "Negative", "endura"),
                stock("ektachrome100", "Ektachrome 100", "Reversal"),
                stock("original", "Original 01", "Positive"),
                stock("neutral", "Neutral", "Baseline"),
                stock("pro400h", "Pro 400H", "Negative", "crystal_archive"),
                stock("vision3_250d", "Vision3 250D", "Negative", "kodak_2383"),
                stock("aerocolor125", "Aerocolor 125", "Negative", "lab_scan_m"),
                stock("fp100c", "FP-100C", "Instant"),
            ),
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = paperModels,
            inputVersion = "iv1",
            transform = "tr1",
        )

        assertEquals(5, PrintPaper.entries.size)
        val v3 = catalog.stockById("vision3_250d")!!
        assertEquals("kodak_2383", v3.effectivePaper(null, catalog))
        assertNull(v3.overridePaper("kodak_2383", catalog))
        assertEquals("endura", v3.overridePaper("endura", catalog))
        assertEquals("Endura", v3.outputBadge("endura", catalog))
        assertNull(v3.outputBadge("kodak_2383", catalog))

        val fp = catalog.stockById("fp100c")!!
        assertTrue(fp.instant)
        assertFalse(fp.paper)
        assertNull(fp.overridePaper("kodak_2383", catalog))
        assertEquals(listOf(Control.EXPOSURE, Control.WARMTH, Control.TINT), fp.controls)

        val groups = catalog.groupedStocks().map { it.first }
        assertEquals(listOf("Negative", "Reversal", "Instant", "Original", "Baseline"), groups)

        val v3Idx = catalog.indexOfStock("vision3_250d")
        val v3None = Edit(index = v3Idx, assisted = false, paper = null)
        val v3Default = Edit(index = v3Idx, assisted = false, paper = "kodak_2383")
        val v3Endura = Edit(index = v3Idx, assisted = false, paper = "endura")
        assertEquals(v3None.model(v3, catalog), v3Default.model(v3, catalog))
        assertFalse(v3None.model(v3, catalog) == v3Endura.model(v3, catalog))

        val pro = catalog.stockById("pro400h")!!
        val proIdx = catalog.indexOfStock("pro400h")
        assertEquals("crystal_archive", pro.effectivePaper(null, catalog))
        assertEquals(
            Edit(index = proIdx, paper = null).model(pro, catalog),
            Edit(index = proIdx, paper = "crystal_archive").model(pro, catalog),
        )
        assertFalse(
            Edit(index = proIdx, paper = null).model(pro, catalog) ==
                Edit(index = proIdx, paper = "kodak_2383").model(pro, catalog),
        )

        val aero = catalog.stockById("aerocolor125")!!
        val aeroIdx = catalog.indexOfStock("aerocolor125")
        assertEquals("lab_scan_m", aero.effectivePaper(null, catalog))
        assertEquals(
            Edit(index = aeroIdx, paper = null).model(aero, catalog),
            Edit(index = aeroIdx, paper = "lab_scan_m").model(aero, catalog),
        )

        val fpIdx = catalog.indexOfStock("fp100c")
        assertEquals(
            Edit(index = fpIdx, paper = null).model(fp, catalog),
            Edit(index = fpIdx, paper = "kodak_2383").model(fp, catalog),
        )
    }

    @Test
    fun underReviewGroupingAndTungstenTiming() {
        val paperModels = mapOf(
            "endura" to "pm-endura",
            "crystal_archive" to "pm-ca",
            "kodak_2383" to "pm-2383",
            "lab_scan_m" to "pm-scan",
        )
        fun stock(
            id: String,
            name: String,
            family: String,
            defPaper: String? = null,
            underReview: Boolean = false,
            tungsten: Boolean = false,
        ) = Stock(
            id = id, name = name, family = family,
            model = "m-$id", fast = "f-$id", revision = "$id-v1",
            defaultPaper = defPaper, underReview = underReview, tungsten = tungsten,
            axes = null, baseline = null,
            areaModel = "m-$id", areaRevision = "$id-v1",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val catalog = Catalog(
            stocks = listOf(
                stock("negative", "Portra 400", "Negative", "endura"),
                stock("ektachrome100", "Ektachrome 100", "Reversal"),
                stock("original", "Original 01", "Positive"),
                stock("neutral", "Neutral", "Baseline"),
                stock("gold200", "Gold 200", "Negative", "endura", underReview = true),
                stock("vision3_500t", "Vision3 500T", "Negative", "kodak_2383", underReview = true, tungsten = true),
                stock("velvia50", "Velvia 50", "Reversal", null, underReview = true),
            ),
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = paperModels,
            inputVersion = "iv1",
            transform = "tr1",
        )
        val grouped = catalog.groupedStocks()
        assertEquals(listOf("Negative", "Reversal", "Original", "Under Review", "Baseline"), grouped.map { it.first })
        val reviewIds = grouped.first { it.first == "Under Review" }.second.map { it.second.id }
        assertEquals(listOf("gold200", "vision3_500t", "velvia50"), reviewIds)
        val reviewSubgroups = catalog.underReviewSubgroups()
        assertEquals(
            listOf(UnderReviewCategory.COLOR_NEGATIVE, UnderReviewCategory.CINEMA, UnderReviewCategory.REVERSAL),
            reviewSubgroups.map { it.first },
        )
        assertEquals(listOf("gold200"), reviewSubgroups[0].second.map { it.second.id })
        assertEquals(listOf("vision3_500t"), reviewSubgroups[1].second.map { it.second.id })
        assertEquals(listOf("velvia50"), reviewSubgroups[2].second.map { it.second.id })

        val v500 = catalog.stockById("vision3_500t")!!
        assertTrue(v500.usesLabTiming)
        assertTrue(v500.hasOneLightEnlarger)
        val gold = catalog.stockById("gold200")!!
        assertFalse(gold.usesLabTiming)
        assertFalse(gold.hasOneLightEnlarger)

        val idx = catalog.indexOfStock("vision3_500t")
        val wb = doubleArrayOf(1.22, 0.96, 0.47)
        val baseModel = Edit(index = idx, oneLight = false).model(v500, catalog, null)
        val timedModel = Edit(index = idx, oneLight = false).model(v500, catalog, wb)
        val olModel = Edit(index = idx, oneLight = true).model(v500, catalog, wb)
        assertFalse(baseModel == timedModel)
        assertFalse(baseModel == olModel)
        assertFalse(timedModel == olModel)
    }

    @Test
    fun cameraShotFilenameParsesTimestampAspectAndStock() {
        val ekt = CameraShotFilename.parse("FC_20261222_121344_4x3_ektachrome100")
        assertNotNull(ekt)
        assertEquals(CameraAspect.FOUR_THREE, ekt!!.aspect)
        assertEquals("ektachrome100", ekt.stockId)

        val xpan = CameraShotFilename.parse("FC_20261219_131301_65x24_vision3_250d")
        assertNotNull(xpan)
        assertEquals(CameraAspect.XPAN_65_24, xpan!!.aspect)
        assertEquals("vision3_250d", xpan.stockId)
        assertTrue("Later capture should have larger timestamp", ekt.createdMs > xpan.createdMs)

        val cs = CameraShotFilename.parse("FC_20261221_002043_3x2_cinestill800t")
        assertNotNull(cs)
        assertEquals(CameraAspect.THREE_TWO, cs!!.aspect)
        assertEquals("cinestill800t", cs.stockId)

        assertNull(CameraShotFilename.parse("IMG_20261222_121344"))
        assertNull(CameraShotFilename.parse("FC_notadate_4x3_ektachrome100"))
    }

    @Test
    fun externalBackedFrameDisplayNameAndDefaults() {
        val f = Frame(
            id = "abc123",
            name = "FC_20261222_121344_4x3_ektachrome100",
            file = "original.dng",
            width = 4000,
            height = 3000,
            anchor = 3.3,
            createdMs = 1700000000000L,
            sourceUri = "content://media/external/images/media/42",
            sourceRelativePath = "Pictures/Film Computer/Camera/RAW",
            sourceSize = 24999532L,
        )
        assertEquals("dng", f.extension)
        assertEquals("FC_20261222_121344_4x3_ektachrome100.dng", f.externalDisplayName)
        assertEquals(24999532L, f.sourceSize)
        assertEquals("Pictures/Film Computer/Camera/RAW", f.sourceRelativePath)
    }

    @Test
    fun staleS24UltraFrameRefreshesFromCatalogAndPersistsCameraMetadata() {
        val catalog = Catalog(
            stocks = emptyList(),
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "",
            balanceModel = "",
            paperModels = emptyMap(),
            inputVersion = "",
            transform = "",
            cameraProfiles = mapOf("dng/samsung/sm-s928n" to 1.75),
        )
        // Even if an existing frame previously cached cameraEV = 0.0, cameraModel lets Camera Exposure
        // resolve the updated +1.75 EV profile live while Linear RAW and Auto remain distinct.
        val stale = Frame(
            id = "s24frame",
            name = "FC_20261229_192755_4x3_ektachrome100",
            file = "original.dng",
            width = 4000,
            height = 3000,
            anchor = 0.0,
            createdMs = 1700000000000L,
            sourceUri = "content://media/external/images/media/99",
            cameraEV = 0.0,
            cameraModel = "samsung/SM-S928N",
            dngBaselineEV = 0.0,
        )
        val cameraEdit = stale.freshEdit(catalog)
        assertEquals(1.75, cameraEdit.inputAnchor(stale, catalog)!!, 1e-9)
        assertEquals(0.0, cameraEdit.selectRawExposure(RAWExposure.LINEAR).inputAnchor(stale, catalog)!!, 1e-9)
        assertNull(cameraEdit.withAutoExposure(true).inputAnchor(stale, catalog))

        // LibraryStore must persist cameraModel and dngBaselineEV across save/reload.
        val tmpDir = kotlin.io.path.createTempDirectory("fc-store-test").toFile()
        try {
            val store = LibraryStore(tmpDir)
            store.saveFrame(stale)
            val loaded = store.loadFrames().single { it.id == stale.id }
            assertEquals("samsung/SM-S928N", loaded.cameraModel)
            assertEquals(0.0, loaded.dngBaselineEV!!, 1e-9)
            assertEquals(1.75, cameraEdit.inputAnchor(loaded, catalog)!!, 1e-9)
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun negativeFidelityRecipeRoundTripAndSavedEditPreservation() {
        val portra = Stock(
            id = "negative", name = "Portra 400", family = "Negative",
            model = "m-neg", fast = "f-neg", revision = "portra400-endura-v1",
            defaultPaper = "endura", axes = null, baseline = null,
            areaModel = "area-neg", areaRevision = "portra400-endura-v2",
            grainModel = null, grainRevision = null, grainScale = 1.0,
            fidelityModel = "fid-neg", fidelityFast = "fid-fast-neg",
            fidelityRevision = "portra400-endura-v3",
        )
        val slide = Stock(
            id = "ektachrome100", name = "Ektachrome 100", family = "Reversal",
            model = "m-e100", fast = "f-e100", revision = "ektachrome100-v1",
            defaultPaper = null, axes = null, baseline = null,
            areaModel = "area-e100", areaRevision = "ektachrome100-v2",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val catalog = Catalog(
            stocks = listOf(portra, slide),
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = mapOf("endura" to "pm-endura"),
            inputVersion = "iv1",
            transform = "tr1",
            fidelityModel = "nf-ref",
            fidelityFastModel = "nf-fast",
            partialHighlightModel = "ph-v2",
            bayerChromaCleanModel = "bcc-v1",
        )
        val frame = Frame("neg-fid", "shot", "original.dng", 4000, 3000, 1.5, 0L, cameraEV = 1.5)

        // Fresh Portra 400 edit enables all four negative fidelity flags and encodes v3.
        val fresh = frame.freshEdit(catalog, 0)
        assertTrue(fresh.useFullFidelity(portra))
        assertFalse(fresh.useAnyFidelity(slide))
        assertEquals("portra400-endura-v3", fresh.revision(portra, catalog))
        val v3Json = RecipeCodec.encode(frame, fresh, Decision(), catalog, anchorOverride = 1.5)
        val v3Obj = JSONObject(v3Json)
        assertEquals("portra400-endura-v3", v3Obj.getString("stock_revision"))
        val v3Settings = v3Obj.getJSONObject("settings")
        assertTrue(v3Settings.getBoolean("asymmetric_dir"))
        assertTrue(v3Settings.getBoolean("two_pop_grain"))
        assertTrue(v3Settings.getBoolean("highlight_recovery"))
        assertTrue(v3Settings.getBoolean("bayer_chroma_clean"))
        assertTrue(v3Settings.getBoolean("raw_chroma_clean"))
        val v3Replay = RecipeCodec.decodeAndReplay(v3Json, frame, catalog)
        assertTrue(v3Replay.useFullFidelity(portra))
        assertEquals(v3Obj.getString("renderer_sha256"), v3Replay.model(portra, catalog))
        assertEquals(2, v3Replay.rawNoiseMode(portra))
        assertEquals(2, fresh.copy(stockGrain = true).rawNoiseMode(portra))
        assertEquals(2, fresh.copy(areaGrain = false).rawNoiseMode(portra))
        v3Settings.remove("raw_noise_version")
        val chromaOnly = RecipeCodec.decodeAndReplay(v3Obj.toString(), frame, catalog)
        assertEquals(1, chromaOnly.rawNoiseMode(portra))
        assertEquals(1, chromaOnly.rawNoiseMode(slide))
        v3Settings.remove("raw_chroma_clean")
        val oldV3 = RecipeCodec.decodeAndReplay(v3Obj.toString(), frame, catalog)
        assertFalse(oldV3.rawChromaClean)
        assertEquals(1, oldV3.rawNoiseMode(portra))
        assertTrue(oldV3.useRawChromaClean(portra))
        assertFalse(oldV3.useRawChromaClean(slide))
        assertFalse(oldV3.copy(stockGrain = true).useRawChromaClean(portra))
        assertTrue(fresh.copy(stockGrain = true).useRawChromaClean(portra))
        assertTrue(fresh.copy(areaGrain = false).useRawChromaClean(portra))

        // Legacy saved Android edit without fidelity keys must NOT silently upgrade.
        val tmpDir = kotlin.io.path.createTempDirectory("fc-fid-store").toFile()
        try {
            val store = LibraryStore(tmpDir)
            val preFidelity = store.decodeEdit(JSONObject("""{"areaGrain":true,"index":0,"assisted":false}"""))
            assertFalse(preFidelity.useAnyFidelity(portra))
            assertEquals("portra400-endura-v2", preFidelity.revision(portra, catalog))
            assertEquals("area-neg", preFidelity.model(portra, catalog))
            // Legacy v2 recipe replays identically with fidelity disabled.
            val v2Json = RecipeCodec.encode(frame, preFidelity, Decision(), catalog, anchorOverride = 1.5)
            val v2Obj = JSONObject(v2Json)
            assertEquals("portra400-endura-v2", v2Obj.getString("stock_revision"))
            assertFalse(v2Obj.getJSONObject("settings").has("asymmetric_dir"))
            val v2Replay = RecipeCodec.decodeAndReplay(v2Json, frame, catalog)
            assertFalse(v2Replay.useAnyFidelity(portra))
            assertFalse(v2Replay.useRawChromaClean(portra))
            assertEquals("portra400-endura-v2", v2Replay.revision(portra, catalog))
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun rawChromaCleanupFollowsTheInputAcrossProfilesAndPreservesLegacyEdits() {
        val stocks = listOf(
            "original" to "Original", "neutral" to "Baseline", "natural" to "Baseline",
            "ektachrome100" to "Reversal", "acros100" to "B&W", "fp100c" to "Instant",
        ).map { (id, family) ->
            Stock(
                id = id, name = id, family = family, model = "m-$id", fast = "f-$id", revision = "$id-v1",
                axes = null, baseline = null, areaModel = "area-$id", areaRevision = "$id-v2",
                grainModel = null, grainRevision = null, grainScale = 1.0,
            )
        }
        val catalog = Catalog(
            stocks = stocks, raw = setOf("3fr"), compatible = emptyList(), lenses = emptyList(),
            lensModel = "", balanceModel = "", paperModels = emptyMap(), inputVersion = "iv1", transform = "tr",
        )
        val frame = Frame("test-raw", "shot", "original.3FR", 4000, 3000, 0.0, 0L, sourceUri = "content://shot")
        val fresh = frame.freshEdit(catalog)
        for ((index, stock) in stocks.withIndex()) {
            val edit = fresh.copy(index = index, finish = fresh.finish.copy(grain = 0.0))
            val recipe = JSONObject(RecipeCodec.encode(frame, edit, Decision(), catalog))
            val settings = recipe.getJSONObject("settings")
            assertTrue(settings.getBoolean("raw_chroma_clean"))
            assertFalse(settings.has("bayer_chroma_clean"))
            assertEquals(2, settings.getInt("raw_noise_version"))
            assertEquals(2, RecipeCodec.decodeAndReplay(recipe.toString(), frame, catalog).rawNoiseMode(stock))
            for (bad in listOf(0, 3, 1.5, true, "2")) {
                settings.put("raw_noise_version", bad)
                assertTrue(runCatching { RecipeCodec.decodeAndReplay(recipe.toString(), frame, catalog) }.isFailure)
            }
            settings.remove("raw_noise_version")
            val chroma = RecipeCodec.decodeAndReplay(recipe.toString(), frame, catalog)
            assertEquals(1, chroma.rawNoiseMode(stock))
            assertFalse(JSONObject(RecipeCodec.encode(frame, chroma, Decision(), catalog))
                .getJSONObject("settings").has("raw_noise_version"))
            if (!stock.isDigital) {
                assertEquals(2, MeterCacheKey.from(frame, edit.copy(assisted = true), catalog)?.rawNoiseMode)
                assertEquals(1, MeterCacheKey.from(frame, chroma.copy(assisted = true), catalog)?.rawNoiseMode)
            }

            // Older recipes have the same renderer hash and stock revision, but skip RAW cleanup.
            settings.remove("raw_chroma_clean")
            val legacy = RecipeCodec.decodeAndReplay(recipe.toString(), frame, catalog)
            assertFalse(legacy.useRawChromaClean(stock))
            assertFalse(JSONObject(RecipeCodec.encode(frame, legacy, Decision(), catalog))
                .getJSONObject("settings").has("raw_chroma_clean"))
        }
        val jpeg = frame.copy(file = "original.jpg")
        assertFalse(jpeg.freshEdit(catalog).rawChromaClean)
        assertFalse(JSONObject(RecipeCodec.encode(jpeg, fresh, Decision(), catalog))
            .getJSONObject("settings").has("raw_chroma_clean"))
        val assisted = fresh.copy(assisted = true)
        val legacy = assisted.copy(rawChromaClean = false)
        assertFalse(MeterCacheKey.from(frame, assisted, catalog) == MeterCacheKey.from(frame, legacy, catalog))
        assertEquals(MeterCacheKey.from(jpeg, assisted, catalog), MeterCacheKey.from(jpeg, legacy, catalog))

        val tmpDir = kotlin.io.path.createTempDirectory("fc-raw-clean").toFile()
        try {
            val store = LibraryStore(tmpDir)
            store.saveFrame(frame)
            assertEquals(2, store.loadEdit(store.loadFrames().single(), catalog, 0).rawNoiseMode(stocks.first()))
            store.saveFrame(frame.copy(defaultRawNoiseVersion = 1))
            val oldFrame = store.loadFrames().single()
            assertEquals(1, store.loadEdit(oldFrame, catalog, 0).rawNoiseMode(stocks.first()))
            assertEquals(2, oldFrame.freshEdit(catalog).rawNoiseMode(stocks.first()))
            store.saveFrame(frame.copy(defaultRawChromaClean = false))
            assertFalse(store.loadEdit(store.loadFrames().single(), catalog, 0).rawChromaClean)
            store.saveEdit(frame.id, fresh)
            assertEquals(fresh, store.loadEdit(frame, catalog, 0))
            // Older nonnegative edits can carry an inactive, true negative-only flag.
            val old = store.encodeEdit(fresh).apply { remove("rawNoiseVersion") }
            assertEquals(1, store.decodeEdit(old).rawNoiseMode(stocks.first()))
            old.remove("rawChromaClean")
            val restored = store.decodeEdit(old)
            assertTrue(restored.bayerChromaClean)
            assertFalse(restored.useRawChromaClean(stocks.first()))
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun optInDarkroomOpticalLabSplitGradeDrumScanAndEnlargerBurnRoundTrip() {
        val portra = Stock(
            id = "negative", name = "Portra 400", family = "Negative",
            model = "m-neg", fast = "f-neg", revision = "portra400-endura-v1",
            defaultPaper = "endura", axes = null, baseline = null,
            areaModel = "area-neg", areaRevision = "portra400-endura-v2",
            grainModel = null, grainRevision = null, grainScale = 1.0,
            fidelityModel = "fid-neg", fidelityFast = "fid-fast-neg",
            fidelityRevision = "portra400-endura-v3",
        )
        fun bwStock(id: String, name: String) = Stock(
            id = id, name = name, family = "B&W",
            model = "m-$id", fast = "f-$id", revision = "$id-bw-v1",
            defaultPaper = null, axes = null, baseline = null,
            areaModel = "area-$id", areaRevision = "$id-bw-v1",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val bwStocks = listOf(
            bwStock("acros100", "Neopan Acros 100 II"),
            bwStock("trix400", "Tri-X 400"),
            bwStock("delta100", "Ilford Delta 100"),
            bwStock("hp5plus", "Ilford HP5 Plus 400"),
            bwStock("doublex5222", "Kodak Double-X 5222"),
            bwStock("ortho80", "Ilford Ortho Plus 80"),
        )
        val catalog = Catalog(
            stocks = listOf(portra) + bwStocks,
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = PrintPaper.entries.associate { it.code to "pm-${it.code}" },
            inputVersion = "iv1",
            transform = "tr1",
            fidelityModel = "nf-ref",
            fidelityFastModel = "nf-fast",
            partialHighlightModel = "ph-v2",
            bayerChromaCleanModel = "bcc-v1",
            opticalLabModel = "opt-v1",
            displayOutputModel = "disp-v1",
            enlargerBurnModel = "burn-v1",
            bwModel = "bw-v1",
        )
        assertEquals(6, catalog.stocks.count { it.isBW })
        assertTrue(catalog.groupedStocks().any { it.first == "B&W Sheet · Lab" && it.second.size == 6 })

        val frame = Frame("mf-test", "shot", "original.dng", 4000, 3000, 1.5, 0L, cameraEV = 1.5)

        // Color negative with Drum Scan + Optical Lab + Display P3 + Enlarger Burn
        val baseNeg = Edit(index = 0, assisted = false)
        val richNeg = baseNeg.copy(
            paper = "drum_scan",
            chemicalAcutance = true,
            lensGlass = LensGlassMode.VINTAGE,
            devProcess = DevProcessMode.PULL_1,
            sceneLight = SceneLightPrior.FLUORESCENT,
            outputSpace = OutputColorSpace.DISPLAY_P3,
            enlargerBurn = EnlargerBurn(
                gradEv = -0.75, gradY = 0.42, gradFeather = 0.28, gradAngle = 12.0,
                radEv = 0.5, radX = 0.45, radY = 0.55, radRadius = 0.30, radFeather = 0.22,
            ),
        )
        assertFalse(baseNeg.model(portra, catalog) == richNeg.model(portra, catalog))
        val negJson = RecipeCodec.encode(frame, richNeg, Decision(), catalog, anchorOverride = 1.5)
        val negReplay = RecipeCodec.decodeAndReplay(negJson, frame, catalog)
        assertEquals("drum_scan", negReplay.paper)
        assertTrue(negReplay.chemicalAcutance)
        assertEquals(LensGlassMode.VINTAGE, negReplay.lensGlass)
        assertEquals(DevProcessMode.PULL_1, negReplay.devProcess)
        assertEquals(SceneLightPrior.FLUORESCENT, negReplay.sceneLight)
        assertEquals(OutputColorSpace.DISPLAY_P3, negReplay.outputSpace)
        assertEquals(richNeg.enlargerBurn, negReplay.enlargerBurn)

        // B&W Sheet (Ortho Plus 80) with Wratten #25 Red + Physical Split-Grade + Selenium Baryta + 200mm 8x10 gate
        val orthoIdx = catalog.indexOfStock("ortho80")
        val ortho = catalog.stocks[orthoIdx]
        assertTrue(ortho.isBW && ortho.hasPaper && !ortho.paper)
        val bwEdit = Edit(
            index = orthoIdx,
            assisted = false,
            finish = studio.filmcomputer.android.core.Finish(gateMm = 200.0),
            bwFilter = BWContrastFilter.W25,
            bwTone = BWPaperTone.SELENIUM_FB,
            bwSplitSoft = -0.4,
            bwSplitHard = 0.6,
            outputSpace = OutputColorSpace.EDR_2_5,
        )
        assertTrue(bwEdit.isBWSplitGrade(ortho))
        val bwJson = RecipeCodec.encode(frame, bwEdit, Decision(), catalog, anchorOverride = 1.5)
        val bwSettings = JSONObject(bwJson).getJSONObject("settings")
        assertEquals("bw", bwSettings.getString("material"))
        assertEquals("ortho80", bwSettings.getString("bw_stock"))
        assertEquals("W25", bwSettings.getString("bw_filter"))
        assertEquals("selenium_fb", bwSettings.getString("bw_tone"))
        assertEquals(-0.4, bwSettings.getDouble("bw_split_soft"), 1e-9)
        assertEquals(0.6, bwSettings.getDouble("bw_split_hard"), 1e-9)
        val bwReplay = RecipeCodec.decodeAndReplay(bwJson, frame, catalog)
        assertEquals(orthoIdx, bwReplay.index)
        assertEquals(BWContrastFilter.W25, bwReplay.bwFilter)
        assertEquals(BWPaperTone.SELENIUM_FB, bwReplay.bwTone)
        assertEquals(-0.4, bwReplay.bwSplitSoft!!, 1e-9)
        assertEquals(0.6, bwReplay.bwSplitHard!!, 1e-9)
        assertEquals(OutputColorSpace.EDR_2_5, bwReplay.outputSpace)

        // LibraryStore persistence round-trip preserves all opt-in fields
        val tmpDir = kotlin.io.path.createTempDirectory("fc-optin-store").toFile()
        try {
            val store = LibraryStore(tmpDir)
            assertEquals(richNeg, store.decodeEdit(JSONObject(store.encodeEdit(richNeg).toString())))
            assertEquals(bwEdit, store.decodeEdit(JSONObject(store.encodeEdit(bwEdit).toString())))
        } finally {
            tmpDir.deleteRecursively()
        }
    }

    @Test
    fun naturalFinishAndRawBradfordLensShadingParity() {
        fun stock(id: String, name: String, family: String) = Stock(
            id = id, name = name, family = family,
            model = "m-$id", fast = "f-$id", revision = "$id-v1",
            axes = null, baseline = null,
            areaModel = "m-$id", areaRevision = "$id-v1",
            grainModel = null, grainRevision = null, grainScale = 1.0,
        )
        val catalog = Catalog(
            stocks = listOf(
                stock("negative", "Portra 400", "Negative"),
                stock("neutral", "Neutral", "Baseline"),
                stock("natural", "Natural", "Baseline"),
            ),
            raw = setOf("dng"),
            compatible = emptyList(),
            lenses = emptyList(),
            lensModel = "lm",
            balanceModel = "bm",
            paperModels = emptyMap(),
            inputVersion = "iv1",
            transform = "tr1",
            displayOutputModel = "dom1",
            cameraProfiles = mapOf("dng/samsung/sm-s928b" to 1.5),
        )

        val baselineIds = catalog.groupedStocks().first { it.first == "Baseline" }.second.map { it.second.id }
        assertEquals(listOf("natural"), baselineIds)
        assertTrue(Edit().rawBradford)

        val natIdx = catalog.indexOfStock("natural")
        val nat = catalog.stocks[natIdx]
        assertTrue(nat.isDigital)
        assertEquals(RAWExposure.CURRENT_PROFILE_VERSION, 2)

        val frame = Frame(
            id = "raw-nat-1", name = "Test", file = "source.dng",
            width = 4000, height = 3000, anchor = 0.0, createdMs = 0L,
            cameraEV = 1.5, cameraModel = "samsung/sm-s928b", dngBaselineEV = 0.0,
        )
        val edit = Edit(
            index = natIdx,
            assisted = false,
            rawExposure = RAWExposure.CAMERA,
            rawProfileVersion = RAWExposure.CURRENT_PROFILE_VERSION,
            rawBradford = true,
            lensShading = 0.75,
            outputSpace = OutputColorSpace.EDR_2_5,
        )
        assertNull(studio.filmcomputer.android.core.MeterCacheKey.from(frame, edit.copy(assisted = true), catalog))

        // MeterCacheKey changes for film stocks when rawBradford or lensShading toggles
        val negEdit = Edit(index = 0, assisted = true, rawBradford = false, lensShading = 0.0)
        val k0 = studio.filmcomputer.android.core.MeterCacheKey.from(frame, negEdit, catalog)
        val kBr = studio.filmcomputer.android.core.MeterCacheKey.from(frame, negEdit.copy(rawBradford = true), catalog)
        val kLs = studio.filmcomputer.android.core.MeterCacheKey.from(frame, negEdit.copy(lensShading = 0.5), catalog)
        assertFalse(k0 == kBr)
        assertFalse(k0 == kLs)

        val json = RecipeCodec.encode(frame, edit, Decision(), catalog, anchorOverride = 1.5)
        val settings = JSONObject(json).getJSONObject("settings")
        assertEquals("natural", settings.getString("material"))
        assertEquals(2, settings.getInt("raw_profile_version"))
        assertTrue(settings.getBoolean("raw_bradford"))
        assertEquals(0.75, settings.getDouble("lens_shading"), 1e-6)
        assertEquals("edr_2_5", settings.getString("output_space"))

        val replayed = RecipeCodec.decodeAndReplay(json, frame, catalog)
        assertEquals(natIdx, replayed.index)
        assertEquals(2, replayed.rawProfileVersion)
        assertTrue(replayed.rawBradford)
        assertEquals(0.75, replayed.lensShading, 1e-6)
        assertEquals(OutputColorSpace.EDR_2_5, replayed.outputSpace)
        assertTrue(frame.freshEdit(catalog).rawBradford)

        // Legacy recipe omitting raw_bradford replays with Bradford disabled.
        val legacyJson = RecipeCodec.encode(frame, edit.copy(rawBradford = false), Decision(), catalog, anchorOverride = 1.5)
        assertFalse(JSONObject(legacyJson).getJSONObject("settings").has("raw_bradford"))
        val legacyReplayed = RecipeCodec.decodeAndReplay(legacyJson, frame, catalog)
        assertFalse(legacyReplayed.rawBradford)

        val tmpDir = kotlin.io.path.createTempDirectory("fc-nat-store").toFile()
        try {
            val store = LibraryStore(tmpDir)
            assertEquals(edit, store.decodeEdit(JSONObject(store.encodeEdit(edit).toString())))
            val offEdit = edit.copy(rawBradford = false)
            assertFalse(store.decodeEdit(JSONObject(store.encodeEdit(offEdit).toString())).rawBradford)
            val missingKey = JSONObject(store.encodeEdit(edit).toString()).apply { remove("rawBradford") }
            assertTrue(store.decodeEdit(missingKey).rawBradford)
        } finally {
            tmpDir.deleteRecursively()
        }
    }
}
