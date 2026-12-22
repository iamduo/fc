package studio.filmcomputer.android

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageDecoder
import android.os.Build
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import studio.filmcomputer.android.core.Heic10BitEncoder
import studio.filmcomputer.android.core.NativeEngine
import java.io.File
import kotlin.math.abs
import kotlin.math.pow

@RunWith(AndroidJUnit4::class)
class Heic10BitInstrumentedTest {

    private fun srgbToLinear(c: Float): Float =
        if (c <= 0.04045f) c / 12.92f else ((c + 0.055f) / 1.055f).toDouble().pow(2.4).toFloat()

    /**
     * Parses the ISO BMFF `hvcC` box (HEVCDecoderConfigurationRecord) inside a HEIC file
     * and returns Triple(generalProfileIdc, bitDepthLuma, bitDepthChroma).
     */
    private fun parseHvcc(bytes: ByteArray): Triple<Int, Int, Int>? {
        val needle = byteArrayOf('h'.code.toByte(), 'v'.code.toByte(), 'c'.code.toByte(), 'C'.code.toByte())
        for (i in 0..(bytes.size - 24)) {
            if (bytes[i] == needle[0] && bytes[i + 1] == needle[1] &&
                bytes[i + 2] == needle[2] && bytes[i + 3] == needle[3]
            ) {
                val off = i + 4
                val configVersion = bytes[off].toInt() and 0xFF
                if (configVersion != 1) continue
                val profileIdc = bytes[off + 1].toInt() and 0x1F
                val bitDepthLuma = (bytes[off + 17].toInt() and 0x07) + 8
                val bitDepthChroma = (bytes[off + 18].toInt() and 0x07) + 8
                return Triple(profileIdc, bitDepthLuma, bitDepthChroma)
            }
        }
        return null
    }

    @Test
    fun encodesTrue10BitMain10HeicWithAccurateColorsAndTiling() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        assertTrue("Device should report 10-bit HEIC support", Heic10BitEncoder.isSupported())

        // Non-512-multiple dimensions (3x2 grid of 512x512 tiles) to exercise multi-tile + edge clamping
        val w = 1200
        val h = 700
        val rgb = FloatArray(w * h * 3)

        // 6 vertical color bands: Black, White, Mid-gray (128), Red (220,30,30), Green (30,200,40), Blue (30,60,220)
        val bands = arrayOf(
            intArrayOf(0, 0, 0),
            intArrayOf(255, 255, 255),
            intArrayOf(128, 128, 128),
            intArrayOf(220, 30, 30),
            intArrayOf(30, 200, 40),
            intArrayOf(30, 60, 220),
        )
        val bandW = w / bands.size
        for (y in 0 until h) {
            for (x in 0 until w) {
                val bi = (x / bandW).coerceAtMost(bands.lastIndex)
                val c = bands[bi]
                val idx = (y * w + x) * 3
                rgb[idx] = srgbToLinear(c[0] / 255f)
                rgb[idx + 1] = srgbToLinear(c[1] / 255f)
                rgb[idx + 2] = srgbToLinear(c[2] / 255f)
            }
        }

        val handle = NativeEngine.nativeCreateLinearFromFloat(rgb, w, h)
        assertTrue("nativeCreateLinearFromFloat failed", handle != 0L)

        val outFile = File(context.cacheDir, "test_10bit_check.heic")
        try {
            val ok = Heic10BitEncoder.encode(handle, w, h, outFile, quality = 96)
            assertTrue("Heic10BitEncoder.encode returned false", ok)
            assertTrue("Output file missing or empty", outFile.exists() && outFile.length() > 1000)

            val bytes = outFile.readBytes()
            val hvcc = parseHvcc(bytes)
            assertTrue("hvcC box not found in HEIC", hvcc != null)
            val (profileIdc, lumaBits, chromaBits) = hvcc!!
            Log.i("Heic10BitTest", "HEIC size=${bytes.size}B, profileIdc=$profileIdc, lumaBits=$lumaBits, chromaBits=$chromaBits")
            assertEquals("Expected HEVC Main 10 profile_idc=2", 2, profileIdc)
            assertEquals("Expected 10-bit luma depth", 10, lumaBits)
            assertEquals("Expected 10-bit chroma depth", 10, chromaBits)

            // Decode back with Android ImageDecoder and verify dimensions + patch RGB accuracy
            val decoded = ImageDecoder.decodeBitmap(ImageDecoder.createSource(outFile)) { dec, _, _ ->
                dec.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
            try {
                assertEquals(w, decoded.width)
                assertEquals(h, decoded.height)

                for (bi in bands.indices) {
                    val sx = bi * bandW + bandW / 2
                    // Sample both top tile (y=250) and bottom tile (y=600) to verify tile alignment!
                    for (sy in intArrayOf(250, 600)) {
                        val px = decoded.getPixel(sx, sy)
                        val dr = abs(Color.red(px) - bands[bi][0])
                        val dg = abs(Color.green(px) - bands[bi][1])
                        val db = abs(Color.blue(px) - bands[bi][2])
                        Log.i(
                            "Heic10BitTest",
                            "Band $bi @($sx,$sy): got=(${Color.red(px)},${Color.green(px)},${Color.blue(px)}) " +
                                "exp=(${bands[bi][0]},${bands[bi][1]},${bands[bi][2]}) delta=($dr,$dg,$db)"
                        )
                        assertTrue("Band $bi @($sx,$sy) R delta $dr too large", dr <= 10)
                        assertTrue("Band $bi @($sx,$sy) G delta $dg too large", dg <= 10)
                        assertTrue("Band $bi @($sx,$sy) B delta $db too large", db <= 10)
                    }
                }
            } finally {
                decoded.recycle()
            }
        } finally {
            NativeEngine.nativeReleaseRaster(handle)
            outFile.delete()
        }
    }

    @Test
    fun encodesOddDimensionXpanAndPreserves10BitGradientLevels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        assertTrue(Heic10BitEncoder.isSupported())

        // Exact XPan 65:24 on 12MP 4:3 sensor: 4000 x 1477 (odd height, 8x3 = 24 tiles)
        val w = 4000
        val h = 1477
        val rgb = FloatArray(w * h * 3)
        // Smooth horizontal ramp across full 0..1 sRGB range (gives 1024 distinct 10-bit luma steps!)
        val rowLin = FloatArray(w) { x -> srgbToLinear(x.toFloat() / (w - 1).toFloat()) }
        for (y in 0 until h) {
            val rowOff = y * w * 3
            for (x in 0 until w) {
                val v = rowLin[x]
                val idx = rowOff + x * 3
                rgb[idx] = v
                rgb[idx + 1] = v
                rgb[idx + 2] = v
            }
        }

        val handle = NativeEngine.nativeCreateLinearFromFloat(rgb, w, h)
        assertTrue(handle != 0L)
        val outFile = File(context.cacheDir, "test_10bit_xpan.heic")
        try {
            val t0 = System.currentTimeMillis()
            val ok = Heic10BitEncoder.encode(handle, w, h, outFile, quality = 96)
            val elapsedMs = System.currentTimeMillis() - t0
            assertTrue("10-bit XPan encode failed", ok)

            val bytes = outFile.readBytes()
            val hvcc = parseHvcc(bytes)
            assertTrue("hvcC missing", hvcc != null)
            assertEquals(2, hvcc!!.first)
            assertEquals(10, hvcc.second)
            assertEquals(10, hvcc.third)

            // Decode with ImageDecoder and inspect raw 10-bit pixel integers via copyPixelsToBuffer
            val decoded = ImageDecoder.decodeBitmap(ImageDecoder.createSource(outFile)) { dec, _, _ ->
                dec.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                dec.memorySizePolicy = ImageDecoder.MEMORY_POLICY_DEFAULT
            }
            try {
                assertEquals(w, decoded.width)
                assertEquals(h, decoded.height)
                val distinctLuma = HashSet<Int>(1024)
                val yMid = h / 2
                if (decoded.config == Bitmap.Config.RGBA_1010102) {
                    val rowBuf = java.nio.ByteBuffer.allocate(w * h * 4).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                    decoded.copyPixelsToBuffer(rowBuf)
                    rowBuf.rewind()
                    val intBuf = rowBuf.asIntBuffer()
                    val rowOff = yMid * w
                    for (x in 0 until w) {
                        val packed = intBuf.get(rowOff + x)
                        distinctLuma.add(packed and 0x3FF) // raw 10-bit R channel
                    }
                    assertTrue(
                        "Expected >= 800 distinct 10-bit ramp levels (got ${distinctLuma.size})",
                        distinctLuma.size >= 800
                    )
                } else {
                    for (x in 0 until w) {
                        val col = decoded.getColor(x, yMid)
                        distinctLuma.add((col.red() * 1023f + 0.5f).toInt().coerceIn(0, 1023))
                    }
                }
                Log.i(
                    "Heic10BitTest",
                    "XPan ${w}x${h}: encoded in ${elapsedMs}ms, size=${bytes.size}B, " +
                        "decodedConfig=${decoded.config}, distinct10BitLevels=${distinctLuma.size}"
                )
            } finally {
                decoded.recycle()
            }
        } finally {
            NativeEngine.nativeReleaseRaster(handle)
            outFile.delete()
        }
    }
}
