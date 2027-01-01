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
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Random
import java.util.UUID
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sqrt

@RunWith(AndroidJUnit4::class)
class ScanEngineSmokeTest {
    // One uncompressed RGGB strip, identity camera matrix, neutral white balance.
    // Generate a noisy exposure ramp so the test needs no camera files or network.
    private fun bayerRamp(): ByteArray {
        val w = 512
        val h = 320
        val start = 512
        val b = ByteBuffer.allocate(start + w * h * 2).order(ByteOrder.LITTLE_ENDIAN)
        b.putShort(0x4949).putShort(42).putInt(8).putShort(0)
        fun tag(id: Int, type: Int, value: Int, count: Int = 1) {
            b.putShort(id.toShort()).putShort(type.toShort()).putInt(count).putInt(value)
        }
        tag(256, 4, w)
        tag(257, 4, h)
        tag(258, 3, 16)
        tag(259, 3, 1)
        tag(262, 3, 32803)
        tag(273, 4, start)
        tag(277, 3, 1)
        tag(278, 4, h)
        tag(279, 4, w * h * 2)
        tag(33421, 3, 0x00020002, 2)
        tag(33422, 1, 0x02010100, 4)
        tag(50706, 1, 0x0401, 4)
        tag(50707, 1, 0x0101, 4)
        tag(50708, 2, 320, 19)
        tag(50714, 3, 512)
        tag(50717, 4, 65535)
        tag(50721, 10, 352, 9)
        tag(50728, 5, 424, 3)
        tag(50778, 3, 21)
        b.putShort(8, ((b.position() - 10) / 12).toShort())
        b.position(320)
        b.put("Film Computer Test".toByteArray()).put(0)
        b.position(352)
        repeat(9) { b.putInt(if (it % 4 == 0) 1 else 0).putInt(1) }
        repeat(3) { b.putInt(1).putInt(1) }
        b.position(start)
        val rng = Random(8)
        val signal = DoubleArray(w) { 128 * 250.0.pow(it.toDouble() / (w - 1)) }
        repeat(h) {
            for (v in signal) {
                val code = 512 + v + sqrt(14 * v + 64) * rng.nextGaussian()
                b.putShort(code.toInt().coerceIn(0, 65535).toShort())
            }
        }
        return b.array()
    }

    @Test fun rawCleanupAgreesAcrossPreviewZoomExportAndReplay() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val temp = File(app.cacheDir, "bayer-test-${UUID.randomUUID()}").apply { mkdirs() }
        val context = object : ContextWrapper(app) {
            override fun getFilesDir() = temp
            override fun getCacheDir() = temp
        }
        val materials = MaterialsManager(app)
        val engine = DarkroomEngine(context, materials, LibraryStore(context))
        try {
            val catalog = materials.ensureReady()
            val bytes = bayerRamp()
            val file = File(temp, "ramp.dng").apply { writeBytes(bytes) }
            val (frame, _) = engine.importLocalFile(file, "Ramp", "dng")
            val natural = catalog.stocks.first { it.id == "natural" }
            val fresh = frame.initialEdit(catalog, catalog.indexOfStock(natural.id)).copy(finish = Finish(grain = 0.0))
            val chroma = fresh.copy(rawNoiseVersion = 1)
            val legacy = chroma.copy(rawChromaClean = false)
            val fixtures = if (InstrumentationRegistry.getArguments().getString("scanFixtures") == "true") {
                File(app.cacheDir, "scan-parity").apply {
                    mkdirs()
                    File(this, "ramp.dng").writeBytes(bytes)
                }
            } else null
            val images = mutableListOf<Bitmap>()
            suspend fun preview(edit: Edit) = checkNotNull(engine.renderPreview(frame, edit, Decision()))
            for ((mode, edit) in listOf(2 to fresh, 1 to chroma, 0 to legacy)) {
                assertEquals(mode, edit.rawNoiseMode(natural))
                val full = preview(edit)
                assertFalse(images.any { it.sameAs(full) })
                images.add(full)
                val tile = checkNotNull(engine.renderScanDetail(frame, edit, Decision(), 0.5f, 0.5f, 126, 94))
                assertNear(Bitmap.createBitmap(full, (full.width - 126) / 2, (full.height - 94) / 2, 126, 94), tile)
                val png = engine.export(frame, edit, ExportFormat.PNG, includeSidecar = true)
                assertNear(full, checkNotNull(BitmapFactory.decodeFile(png.file.absolutePath)))
                val recipe = checkNotNull(png.sidecarFile).readText()
                val replay = checkNotNull(engine.tryReplayRecipe(recipe, frame))
                assertEquals(mode, replay.rawNoiseMode(natural))
                assertTrue(full.sameAs(preview(replay)))
                fixtures?.let {
                    File(it, "ramp-$mode.film.json").writeText(recipe)
                    png.file.copyTo(File(it, "ramp-$mode.png"), overwrite = true)
                }
            }
            assertTrue(images.first().sameAs(preview(fresh)))
            // The ramp has no vertical detail. Measure adjacent rows in the midtones.
            fun noise(image: Bitmap): Int {
                var total = 0
                for (x in 128 until 384) for (y in 1 until image.height) {
                    total += abs(Color.green(image.getPixel(x, y)) - Color.green(image.getPixel(x, y - 1)))
                }
                return total
            }
            assertTrue(noise(images[0]) < noise(images[1]) * 0.85)
        } finally {
            engine.clearScanCache()
            temp.deleteRecursively()
        }
    }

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
