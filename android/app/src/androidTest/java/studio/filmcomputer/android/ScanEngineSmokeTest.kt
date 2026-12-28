package studio.filmcomputer.android

import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import studio.filmcomputer.android.core.*
import java.io.File
import java.util.UUID
import kotlin.math.abs

@RunWith(AndroidJUnit4::class)
class ScanEngineSmokeTest {
    @Test fun scanUsesDevelopedPixelsAndNativeCoordinates() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val temp = File(app.cacheDir, "scan-test-${UUID.randomUUID()}").apply { mkdirs() }
        val context = object : ContextWrapper(app) {
            override fun getFilesDir() = temp
            override fun getCacheDir() = temp
        }
        val materials = MaterialsManager(app)
        val store = LibraryStore(context)
        val engine = DarkroomEngine(context, materials, store)
        val width = 320
        val height = 200
        try {
            val catalog = materials.ensureReady()
            val source = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            for (y in 0 until source.height) for (x in 0 until source.width) {
                val v = 22 + x * 210 / source.width
                source.setPixel(x, y, Color.rgb(v, v + y % 12, v + (x + y) % 16))
            }
            val bytes = java.io.ByteArrayOutputStream().use {
                assertTrue(source.compress(Bitmap.CompressFormat.PNG, 100, it))
                it.toByteArray()
            }
            source.recycle()
            val frame = Frame(sha256Hex(bytes), "Gradient", "sample.png", width, height, 0.0, 0)
            store.frameDir(frame.id).mkdirs()
            store.frameFile(frame).writeBytes(bytes)
            val stock = catalog.stocks.first { it.paper }
            val base = Edit(index = catalog.indexOfStock(stock.id), assisted = false,
                crop = listOf(0.125, 0.1, 0.75, 0.8))
            val finish = ScanFinish(exposure = 0.75, warmth = 0.12, contrast = 8.0, sharpenAmount = 32.0,
                chromaSmooth = 12.0, grainSmooth = 18.0)
            val edit = base.withScan(stock, finish)
            val decision = Decision()
            suspend fun direct(e: Edit) = checkNotNull(engine.renderPreview(frame, e, decision))
            val original = direct(base)
            val full = direct(edit)
            assertFalse(original.sameAs(full))
            assertTrue(original.sameAs(direct(edit.withScan(stock, ScanFinish.identity))))
            val preview = checkNotNull(engine.renderScanPreview(frame, edit, decision, includeScopes = true))
            assertTrue("Direct and cached Scan disagree", full.sameAs(preview.bitmap))
            assertTrue(full.sameAs(checkNotNull(engine.renderThumbnail(frame, edit, decision))))
            assertTrue(preview.clipping.size == 10 && preview.clipping.all { it in 0f..100f })
            val scopes = checkNotNull(preview.scopes)
            assertEquals(1f, scopes.histLuma.max(), 0.0001f)
            assertTrue(scopes.waveLuma.any { it > 0 } && scopes.vectorscope.any { it > 0 })
            val masked = checkNotNull(engine.renderScanPreview(frame, edit, decision, maskZone = 1))
            assertFalse(full.sameAs(masked.bitmap))
            val clipping = checkNotNull(engine.renderScanPreview(frame, edit, decision, clipping = true))
            assertArrayEquals(preview.clipping, clipping.clipping, 0f)
            val sample = checkNotNull(engine.sampleScanNeutral(frame, edit, decision, 0.5f, 0.5f))
            assertEquals(sample, engine.sampleScanNeutral(frame, base, decision, 0.5f, 0.5f))
            assertNotNull(engine.suggestScanBalance(frame, edit, decision))
            val tile = checkNotNull(engine.renderScanDetail(frame, edit, decision, 0.5f, 0.5f, 64, 48))
            val expected = Bitmap.createBitmap(full, (full.width - 64) / 2, (full.height - 48) / 2, 64, 48)
            assertNear(expected, tile)
            val png = engine.export(frame, edit, ExportFormat.PNG, includeSidecar = true)
            assertNear(full, checkNotNull(BitmapFactory.decodeFile(png.file.absolutePath)))
            val recipe = checkNotNull(png.sidecarFile).readText()
            val replay = checkNotNull(engine.tryReplayRecipe(recipe, frame))
            assertEquals(finish, replay.activeScan(stock))
            assertTrue(full.sameAs(direct(replay)))
            val slide = catalog.stocks.first { it.slide && it.lightboxMatrix != null }
            val lab = base.copy(index = catalog.indexOfStock(slide.id))
            val lightbox = lab.copy(slideView = "lightbox")
            val labImage = direct(lab)
            val transparency = direct(lightbox)
            assertFalse(labImage.sameAs(transparency))
            assertTrue(transparency.sameAs(direct(lab.withScan(slide, finish).copy(slideView = "lightbox"))))
            assertTrue("Lightbox altered the cached Lab Scan", labImage.sameAs(direct(lab)))
            // Opt in to a portable fixture for Mac replay. Only the generated chart is copied.
            if (InstrumentationRegistry.getArguments().getString("scanFixtures") == "true") {
                val dir = File(app.cacheDir, "scan-parity").apply { mkdirs() }
                File(dir, "chart.png").writeBytes(bytes)
                File(dir, "negative.film.json").writeText(recipe)
                File(dir, "slide.film.json").writeText(engine.encodeRecipe(frame, lab.withScan(slide, finish)))
                File(dir, "lightbox.film.json").writeText(engine.encodeRecipe(frame, lightbox))
                png.file.copyTo(File(dir, "android.png"), overwrite = true)
            }
        } finally {
            engine.clearScanCache()
            temp.deleteRecursively()
        }
    }

    private fun assertNear(expected: Bitmap, actual: Bitmap) {
        assertEquals(expected.width, actual.width)
        assertEquals(expected.height, actual.height)
        var maxDifference = 0
        for (y in 0 until expected.height) for (x in 0 until expected.width) {
            val a = expected.getPixel(x, y)
            val b = actual.getPixel(x, y)
            for (shift in 0..16 step 8) {
                maxDifference = maxOf(maxDifference, abs(((a shr shift) and 255) - ((b shr shift) and 255)))
            }
        }
        assertTrue("Largest sRGB channel difference was $maxDifference", maxDifference <= 1)
    }
}
