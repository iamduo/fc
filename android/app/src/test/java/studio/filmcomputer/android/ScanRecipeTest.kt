package studio.filmcomputer.android

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import studio.filmcomputer.android.core.Catalog
import studio.filmcomputer.android.core.Control
import studio.filmcomputer.android.core.Decision
import studio.filmcomputer.android.core.Edit
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.LibraryStore
import studio.filmcomputer.android.core.PrintPaper
import studio.filmcomputer.android.core.RecipeCodec
import studio.filmcomputer.android.core.ScanFinish
import studio.filmcomputer.android.core.Stock
import studio.filmcomputer.android.core.VirtualStock
import studio.filmcomputer.android.core.sha256Hex
import studio.filmcomputer.android.ui.EditingStage
import studio.filmcomputer.android.ui.axesFor
import studio.filmcomputer.android.ui.adjustedCalibration
import studio.filmcomputer.android.ui.controlTitle
import studio.filmcomputer.android.ui.selectOutput
import studio.filmcomputer.android.ui.SavedScanArchive
import studio.filmcomputer.android.ui.ScanState
import studio.filmcomputer.android.ui.ScanMode

class ScanRecipeTest {
    @get:Rule val folder = TemporaryFolder()

    private fun stock(id: String, family: String, paper: String? = null) = Stock(
        id, id, family, "model-$id", "fast-$id", "v1", defaultPaper = paper, axes = null,
        baseline = null, areaModel = "area-$id", areaRevision = "area-v1", grainModel = null,
        grainRevision = null, grainScale = null,
    )

    private val negative = stock("negative", "Negative", "endura")
    private val slide = stock("ektachrome100", "Reversal").copy(lightboxRevision = "slide-v1")
    private val cinema = stock("vision3_250d", "Negative", "kodak_2383")
    private val instant = stock("fp100c", "Instant")
    private val catalog = Catalog(
        stocks = listOf(negative, slide, cinema, instant), raw = setOf("dng"), compatible = emptyList(),
        lenses = emptyList(), lensModel = "lens", balanceModel = "balance",
        paperModels = PrintPaper.entries.associate { it.code to "model-${it.code}" },
        inputVersion = "input", transform = "transform", scanImplementation = "scan-model",
        slideViewModel = "slide-model",
    )
    private val frame = Frame("test", "Test", "original.jpg", 640, 480, 0.0, 0L)
    private val print = ScanFinish(exposure = 0.25, whiteClip = 145.0, midtonesTint = -0.04,
        sharpenAmount = 56.0, sharpenThreshold = 0.025)
    private val scan = ScanFinish(highlights = -7.0, contrast = 18.0, saturation = 112.0)

    private fun encode(edit: Edit) = JSONObject(RecipeCodec.encode(frame, edit, Decision(), catalog))
    private fun replay(json: JSONObject) = RecipeCodec.decodeAndReplay(json.toString(), frame, catalog)

    @Test
    fun stagesOnlyChangeWhereTheExistingAxesAreShown() {
        for (stock in catalog.stocks) {
            val axes = EditingStage.entries.flatMap { stock.axesFor(it) }
            val advanced = if (stock.slide) stock.axesFor(EditingStage.DEVELOP, calibrating = true) else emptyList()
            assertEquals(stock.controls, axes + advanced)
            assertTrue(stock.axesFor(EditingStage.FINISH).isEmpty())
        }
        assertEquals(listOf(Control.EXPOSURE), negative.axesFor(EditingStage.DEVELOP))
        assertEquals(listOf(Control.PAPER, Control.WARMTH, Control.TINT), negative.axesFor(EditingStage.OUTPUT))
        assertEquals(listOf(Control.EXPOSURE), slide.axesFor(EditingStage.DEVELOP))
        assertEquals(listOf(Control.WARMTH, Control.TINT), slide.axesFor(EditingStage.DEVELOP, calibrating = true))
        assertTrue(slide.axesFor(EditingStage.OUTPUT).isEmpty())
        assertEquals("Print Exposure", negative.controlTitle(Control.PAPER, Edit()))
        assertEquals("Printer Exposure", cinema.controlTitle(Control.PAPER, Edit()))
        assertEquals("Scan Balance", negative.controlTitle(Control.PAPER, Edit(paper = "lab_scan_m")))
    }

    @Test
    fun calibrationMarkerIncludesLocksButNotAnAutomaticLabDecision() {
        val automatic = Edit(index = 1, assisted = true, frozen = Decision(delta = mapOf(Control.TINT.id to 0.13)))
        assertEquals(null, automatic.adjustedCalibration())
        assertEquals(Control.TINT, automatic.copy(pins = setOf(Control.TINT)).adjustedCalibration())
        val both = automatic.copy(manual = mapOf(Control.WARMTH to 0.1, Control.TINT to -0.05))
        assertEquals(Control.WARMTH, both.adjustedCalibration())
    }

    @Test
    fun hiddenSlideCalibrationReplaysBeforeBothOutputs() {
        val manual = mapOf(Control.EXPOSURE to -0.25, Control.WARMTH to -0.12, Control.TINT to 0.03)
        val entry = Edit(index = 1, assisted = false, manual = manual).withScan(slide, print)
        for (mode in listOf("lightbox", "lab_scan")) {
            val restored = replay(encode(entry.copy(slideView = mode)))
            manual.forEach { (axis, expected) -> assertEquals(expected, restored.offset(axis), 0.0) }
            assertEquals(mode, restored.slideView)
            assertEquals(if (mode == "lab_scan") print else ScanFinish(), restored.activeScan(slide))
        }
    }

    @Test
    fun outputRoundTripPreservesDevelopAndFinishAndRespectsNativeDefaults() {
        val manual = mapOf(Control.EXPOSURE to -0.75, Control.PAPER to 0.5,
            Control.WARMTH to -0.12, Control.TINT to 0.03)
        val entry = Edit(assisted = false, manual = manual).withScan(negative, print)
        val before = encode(entry).toString()
        val frozen = entry.copy(frozen = Decision())
        assertEquals(frozen, frozen.selectOutput(negative, PrintPaper.ENDURA))
        val selected = entry.selectOutput(negative, PrintPaper.LAB_SCAN_M)
        assertEquals(manual, selected.manual)
        assertEquals(ScanFinish.identity, selected.activeScan(negative))
        val returned = selected.withScan(negative, scan).selectOutput(negative, PrintPaper.ENDURA)
        assertEquals(null, returned.paper)
        assertEquals(before, encode(returned).toString())
        assertEquals(scan, returned.selectOutput(negative, PrintPaper.LAB_SCAN_M).activeScan(negative))
        assertEquals(null, Edit(paper = "endura").selectOutput(cinema, PrintPaper.KODAK_2383).paper)
    }

    @Test
    fun savedProofsAreScopedAndRestoreOnlyTheCurrentStocksOutputs() {
        val library = LibraryStore(folder.root)
        val source = Edit().withScan(negative, print)
            .copy(paper = "crystal_archive").withScan(negative, scan)
        fun proofs(photo: Frame = frame, stock: Stock = negative, version: Catalog = catalog) =
            SavedScanArchive(library, version, photo, stock, source, proofs = true)
        proofs().save("First", source)
        proofs().save("Second", Edit())
        val first = proofs().load().single { it.name == "First" }
        assertEquals(source, first.proof)
        assertTrue(proofs(frame.copy(id = "different")).load().isEmpty())
        assertTrue(proofs(stock = cinema).load().isEmpty())
        assertTrue(proofs(version = catalog.copy(scanImplementation = "new")).load().all { it.proof == null })

        val current = Edit().withScan(slide, print)
        val restored = proofs().restored(checkNotNull(first.proof), current)
        assertEquals(print, restored.activeScan(slide))
        assertEquals(scan, restored.activeScan(negative))
        assertEquals(print, restored.copy(paper = null).activeScan(negative))
        proofs().rename(first, "Renamed")
        val renamed = proofs().load().single { it.name == "Renamed" }
        assertEquals(first.id, renamed.id)
        proofs().delete(renamed)
        assertEquals("Second", proofs().load().single().name)
    }

    @Test
    fun finishPresetsAreReusableOnOtherFramesAndStocks() {
        val library = LibraryStore(folder.root)
        val source = Edit().withScan(negative, print)
        val saved = SavedScanArchive(library, catalog, frame, negative, source, proofs = false)
        saved.save("Print", source)
        val target = Edit(index = 1).withScan(slide, scan)
        val other = SavedScanArchive(library, catalog, frame.copy(id = "another"), slide, target, proofs = false)
        val row = other.load().single()
        assertEquals(print, row.preset)
        assertEquals(null, row.proof)
        other.delete(row)
        assertTrue(saved.load().isEmpty())
    }

    @Test
    fun outputGridStartsWithSavedFinishesAndFinishKeepsItsOwnComparisonDefault() {
        val entry = Edit().withScan(negative, print)
        val output = ScanState(entry, negative, compareOutputs = true)
        assertEquals(ScanMode.OUTPUTS, output.mode)
        assertTrue(output.savedFinishes)
        assertEquals(entry, output.result())
        val finish = ScanState(entry, negative)
        assertEquals(ScanMode.ADJUSTED, finish.mode)
        finish.select(ScanMode.OUTPUTS)
        assertFalse(finish.savedFinishes)
        assertEquals(entry, finish.result())
        val noPapers = ScanState(Edit(index = 1), slide, compareOutputs = true)
        assertEquals(ScanMode.ADJUSTED, noPapers.mode)
        assertFalse(noPapers.savedFinishes)
    }

    @Test
    fun workspaceSeparatesPaperDraftsFromAuditionsAndDevelop() {
        val state = ScanState(Edit(), negative)
        state.commit(print)
        state.choose(PrintPaper.CRYSTAL_ARCHIVE)
        assertTrue(state.finish.isIdentity)
        state.commit(scan)
        state.choose(PrintPaper.ENDURA)
        assertEquals(print, state.finish)
        state.preview(scan)
        assertEquals(scan, state.finish)
        assertEquals(print, state.result().activeScan(negative))
        state.cancelPreview()
        assertEquals(print, state.finish)
        state.reset()
        assertTrue(state.finish.isIdentity)
        state.undo()
        assertEquals(print, state.finish)
        state.redo()
        assertTrue(state.finish.isIdentity)
        assertEquals(scan, state.result().copy(paper = "crystal_archive").activeScan(negative))
        assertEquals(Edit(), state.entry)

        val lightbox = Edit(index = 1).withScan(slide, scan).copy(slideView = "lightbox")
        val reversal = ScanState(lightbox, slide)
        assertEquals("lab_scan", reversal.outputId)
        assertEquals(scan, reversal.finish)
        assertEquals("lab_scan", reversal.result().slideView)
        assertEquals("lightbox", reversal.entry.slideView)
    }

    @Test
    fun stockPaperGrainAndVirtualKeysRemainIndependent() {
        val endura = Edit().withScan(negative, print)
        val lab = endura.copy(paper = "lab_scan_m").withScan(negative, scan)
        assertEquals("negative:area::lab_scan_m", lab.scanStorageKey(negative))
        assertEquals(scan, lab.activeScan(negative))
        assertEquals(print, lab.copy(paper = "endura").activeScan(negative))
        assertTrue(lab.activeScan(cinema).isIdentity)
        assertEquals("kodak_2383", Edit().scanOutputId(cinema))
        assertTrue(lab.copy(stockGrain = true).activeScan(negative).isIdentity)
        assertTrue(lab.copy(areaGrain = false).activeScan(negative).isIdentity)
        val virtual = VirtualStock("New", negative.id, "v1", "render", "tr", mapOf("g.dye" to 0.1))
        val version = lab.copy(virtual = virtual)
        assertEquals("virtual:${virtual.fingerprint}::lab_scan_m", version.scanStorageKey(negative))
        assertTrue(version.activeScan(negative).isIdentity)
        assertEquals(endura.scans, lab.withScan(negative, ScanFinish()).scans)
        assertEquals(lab, lab.withScan(instant, print))
    }

    @Test
    fun libraryRetainsAllFinishesAndReadsLegacyEdits() {
        val library = LibraryStore(folder.root)
        val legacy = library.decodeEdit(JSONObject("""{"manual":{"film_ev":0.5},"index":1}"""))
        assertEquals("lab_scan", legacy.slideView)
        assertEquals(0.5, legacy.offset(Control.EXPOSURE), 0.0)
        assertTrue(legacy.scans.isEmpty())
        assertFalse(library.encodeEdit(legacy).has("scans"))
        val edit = legacy.withScan(slide, scan).copy(index = 0, slideView = "lightbox")
            .withScan(negative, print).copy(paper = "crystal_archive").withScan(negative, scan)
        val json = JSONObject(library.encodeEdit(edit).toString())
        assertEquals(edit, library.decodeEdit(json))
        val damaged = json.getJSONObject("scans").getJSONObject(edit.scanStorageKey(negative))
        damaged.put("white_clip", "broken")
        val recovered = library.decodeEdit(json)
        assertEquals(print, recovered.copy(paper = null).activeScan(negative))
        assertEquals(scan, recovered.copy(slideView = "lab_scan").activeScan(slide))
        assertEquals(legacy.manual, recovered.manual)
    }

    @Test
    fun sidecarOnlyCarriesTheRenderedOutputAndIdentityStaysLegacy() {
        val edit = Edit().withScan(negative, print).copy(paper = "crystal_archive").withScan(negative, scan)
        val encoded = encode(edit)
        assertEquals("filmcomputer.photo.2", encoded.getString("schema"))
        val block = encoded.getJSONObject("scan")
        assertEquals("crystal_archive", block.getString("output"))
        assertEquals("scan-model", block.getString("implementation_sha256"))
        assertEquals(11, block.getJSONObject("tone").length())
        assertEquals(12, block.getJSONObject("color").length())
        assertEquals(5, block.getJSONObject("detail").length())
        val decoded = replay(encoded)
        assertEquals(scan, decoded.activeScan(negative))
        assertEquals(1, decoded.scans.size)
        assertEquals(print, replay(encode(edit.copy(paper = null))).activeScan(negative))
        val reset = encode(edit.withScan(negative, ScanFinish()))
        assertEquals("filmcomputer.photo.1", reset.getString("schema"))
        assertFalse(reset.has("scan"))
        assertTrue(replay(reset).activeScan(negative).isIdentity)
        assertEquals(encode(Edit()).toString(), encode(Edit().withScan(negative, ScanFinish())).toString())
        assertEquals("kodak_2383", encode(Edit(index = 2).withScan(cinema, print))
            .getJSONObject("scan").getString("output"))
    }

    @Test
    fun lightboxHidesTheScanAndUsesItsOwnRendererAndRevision() {
        val lab = Edit(index = 1).withScan(slide, print)
        val active = encode(lab)
        assertEquals("lab_scan", active.getJSONObject("scan").getString("output"))
        assertEquals(print, replay(active).activeScan(slide))
        val lightbox = lab.copy(slideView = "lightbox")
        assertTrue(lightbox.activeScan(slide).isIdentity)
        assertEquals(lab, lightbox.copy(slideView = "lab_scan"))
        val encoded = encode(lightbox)
        assertEquals("filmcomputer.photo.1", encoded.getString("schema"))
        assertEquals("lightbox", encoded.getJSONObject("settings").getString("slide_view"))
        assertEquals(sha256Hex("area-ektachrome100slide-modellightbox"), encoded.getString("renderer_sha256"))
        assertEquals("slide-v1", encoded.getString("stock_revision"))
        assertEquals("lightbox", replay(encoded).slideView)
        encoded.put("schema", "filmcomputer.photo.2").put("scan", active.getJSONObject("scan"))
        assertThrows(IllegalArgumentException::class.java) { replay(encoded) }
    }

    @Test
    fun replayRejectsMissingMismatchedAndMalformedScanSettings() {
        val edit = Edit().withScan(negative, print)
        fun rejects(change: (JSONObject) -> Unit) {
            val recipe = encode(edit)
            change(recipe.getJSONObject("scan"))
            assertThrows(IllegalArgumentException::class.java) { replay(recipe) }
        }
        rejects { it.put("version", 2) }
        rejects { it.put("output", "lab_scan_m") }
        rejects { it.put("implementation_sha256", "another-build") }
        rejects { it.put("extra", 0) }
        rejects { it.getJSONObject("tone").put("white_clip", 201) }
        rejects { it.getJSONObject("color").put("warmth", true) }
        rejects { it.getJSONObject("color").put("shadow_end", 0.59).put("highlight_start", 0.6) }
        rejects { it.getJSONObject("detail").remove("chroma_smooth") }
        rejects { it.getJSONObject("detail").put("grain_smooth", "0") }
        val downgraded = encode(edit).put("schema", "filmcomputer.photo.1")
        assertThrows(IllegalArgumentException::class.java) { replay(downgraded) }
        val missing = encode(Edit()).put("schema", "filmcomputer.photo.2")
        assertThrows(IllegalArgumentException::class.java) { replay(missing) }
        val legacy = encode(Edit(index = 1)).also { it.getJSONObject("settings").put("slide_view", "unknown") }
        assertThrows(IllegalArgumentException::class.java) { replay(legacy) }
    }
}
