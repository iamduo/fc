package studio.filmcomputer.android

import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.Color
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import studio.filmcomputer.android.core.*
import studio.filmcomputer.android.ui.FilmComputerTheme
import studio.filmcomputer.android.ui.ScanState
import studio.filmcomputer.android.ui.ScanWorkspaceContent
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class ScanWorkflowTest {
    @get:Rule val ui = createComposeRule()

    @Test fun editNegativeInScan() = runBlocking {
        // Exercise the production workspace without starting Library discovery.
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val root = File(app.cacheDir, "scan-ui-" + UUID.randomUUID())
        check(root.mkdirs())
        val context = object : ContextWrapper(app) {
            override fun getFilesDir() = root
            override fun getCacheDir() = root
        }
        val store = LibraryStore(context)
        val engine = DarkroomEngine(context, MaterialsManager(app), store)
        val frame = Frame("scan-ui", "Gradient", "gradient.png", 360, 240, 0.0, 0L)
        val visible = mutableStateOf(true)
        var applied: Edit? = null
        try {
            val stock = engine.materials.ensureReady().stocks.first { it.paper }
            val entry = Edit(index = engine.catalog.indexOfStock(stock.id), assisted = false, paper = "endura")
            val pixels = IntArray(frame.width * frame.height) { i ->
                val v = 18 + i % frame.width * 208 / frame.width
                Color.rgb(v, v + i / frame.width % 15, v + i % 9)
            }
            val source = Bitmap.createBitmap(pixels, frame.width, frame.height, Bitmap.Config.ARGB_8888)
            store.frameDir(frame.id).mkdirs()
            store.frameFile(frame).outputStream().use { assertTrue(source.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            source.recycle()
            val state = ScanState(entry, stock)
            ui.setContent {
                FilmComputerTheme {
                    if (visible.value) ScanWorkspaceContent(engine, frame, state,
                        cancel = { visible.value = false },
                        apply = { applied = state.result(); visible.value = false })
                }
            }
            ui.waitUntil(30_000) { state.previewBitmap != null }
            ui.onNodeWithContentDescription("Scan photograph").assertIsDisplayed()
            ui.onNodeWithTag("scan-ruler").assertIsDisplayed()
            if (ui.onAllNodesWithText("Guide").fetchSemanticsNodes().isEmpty()) {
                ui.onNodeWithContentDescription("Scan tools").performClick()
            }
            ui.onNodeWithText("Guide").performClick()
            ui.onNodeWithTag("scan-guide-done").assertIsDisplayed().performClick()

            ui.onNodeWithTag("scan-compare-outputs").performScrollTo().performClick()
            ui.onNodeWithText("Crystal Archive").performClick()
            ui.runOnIdle { assertEquals("crystal_archive", state.outputId) }
            ui.onNodeWithText("Endura").performClick()
            ui.onNodeWithTag("scan-compare-adjusted").performScrollTo().performClick()
            for (tab in listOf("color", "detail", "inspect", "tone")) {
                ui.onNodeWithTag("scan-tab-$tab").performClick().assertIsSelected()
                if (tab == "inspect") ui.waitUntil(20_000) { state.scopes != null }
            }

            ui.onNodeWithText("Pin 2nd").performClick()
            ui.runOnIdle { assertNotNull(state.second) }
            ui.onNodeWithContentDescription("Scan photograph").assertIsDisplayed()
            ui.onNodeWithTag("scan-ruler").assertIsDisplayed()
            ui.onNodeWithText("Clear 2nd").performClick()
            ui.onNodeWithText("1:1").performClick()
            ui.runOnIdle { assertTrue(state.actualPixels) }
            ui.onNodeWithText("Fit").performClick()
            ui.runOnIdle { assertFalse(state.actualPixels) }
            ui.runOnIdle { state.pinned = entry }
            ui.onNodeWithTag("scan-compare-pinned").performScrollTo().performClick()
            ui.onNodeWithText("Stacked").performClick().assertIsSelected()
            ui.onNodeWithTag("scan-compare-wipe").performScrollTo().performClick().assertIsSelected()
            ui.onNodeWithTag("scan-compare-original").performScrollTo().performClick().assertIsSelected()
            ui.onNodeWithTag("scan-compare-adjusted").performScrollTo().performClick()
            ui.onNodeWithContentDescription("Scan exposure +0.50 EV").performClick()
            ui.runOnIdle { assertEquals(0.5, state.committed.exposure, 1e-9) }
            ui.onNodeWithContentDescription("Undo Scan change").performClick()
            ui.runOnIdle { assertEquals(0.0, state.committed.exposure, 1e-9) }
            ui.onNodeWithTag("scan-active-numeric").performClick()
            ui.onNodeWithTag("scan-numeric-value").performTextReplacement("0.25")
            ui.runOnIdle {
                assertEquals(0.25, state.finish.exposure, 1e-9)
                assertEquals(0.0, state.committed.exposure, 1e-9)
            }
            ui.onNodeWithTag("scan-numeric-apply").performScrollTo().performClick()
            ui.onNodeWithTag("scan-apply").assertIsEnabled().performClick()
            ui.runOnIdle {
                val result = checkNotNull(applied)
                assertEquals("endura", result.scanOutputId(stock))
                assertEquals(0.25, result.activeScan(stock).exposure, 1e-9)
                assertEquals(ScanFinish.identity, entry.activeScan(stock))
            }
        } finally {
            ui.runOnIdle { visible.value = false }
            ui.waitForIdle()
            engine.clearScanCache()
            engine.deleteFrameCaches(frame.id)
            root.deleteRecursively()
        }
    }
}
