package studio.filmcomputer.android.core

import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.round

fun sha256Hex(bytes: ByteArray): String {
    val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
    return digest.joinToString("") { "%02x".format(it) }
}

fun sha256Hex(text: String): String = sha256Hex(text.toByteArray(Charsets.UTF_8))

enum class Control(
    val id: String,
    val displayName: String,
    val limit: Double,
    val step: Double,
    val ev: Boolean,
    val recipeMaxManual: Double,
    val recipeMaxDelta: Double,
) {
    EXPOSURE("film_ev", "Exposure", 3.0, 0.5, true, 6.0, 1.01),
    PAPER("print_ev", "Paper", 2.0, 0.5, true, 4.0, 0.5),
    WARMTH("warmth", "Warmth", 0.60, 0.10, false, 2.0, 0.13),
    TINT("tint", "Tint", 0.45, 0.05, false, 2.0, 0.10);

    val maxCenter: Double get() = round2(limit - 2 * step)
    fun round2(value: Double): Double = round(value * 100.0) / 100.0

    fun label(value: Double, unit: Boolean = false): String {
        val n = if (abs(value) < 0.005) 0.0 else value
        val formatted = if (n > 0) String.format(Locale.US, "%+.2f", n) else String.format(Locale.US, "%.2f", n)
        return formatted + if (unit && ev) " EV" else ""
    }

    fun shortLabel(value: Double, unit: Boolean = false): String {
        if (abs(value) < 0.00001) return "0"
        val number = String.format(Locale.US, "%+.2f", value).replace(Regex("\\.?0+$"), "")
        return number + if (unit && ev) " EV" else ""
    }

    fun bounded(n: Double, from: Double): Double =
        min(max(from, limit), max(min(from, -limit), round2(n)))

    fun center(around: Double): Double {
        if (abs(around) > limit + 1e-8) return around
        val snapped = round2(round(around / step) * step)
        return min(maxCenter, max(-maxCenter, snapped))
    }

    fun alignCenter(stored: Double?, value: Double): Double {
        if (abs(value) > limit + 1e-8) return value
        if (stored == null || abs(stored) > limit + 1e-8) return center(value)
        val c = min(maxCenter, max(-maxCenter, stored))
        val low = c - 2 * step
        val high = c + 2 * step
        if (value > low + 1e-8 && value < high - 1e-8) return c
        if (value >= high - 1e-8) {
            val count = max(1.0, ceil((value - step - c) / step - 1e-8))
            return min(maxCenter, round2(c + count * step))
        }
        val count = max(1.0, ceil((c - (value + step)) / step - 1e-8))
        return max(-maxCenter, round2(c - count * step))
    }

    fun stops(centeredAt: Double, value: Double): List<Double> {
        if (abs(value) > limit + 1e-8) {
            return if (value > limit) {
                (-4..0).map { i -> if (i == 0) value else round2(value + i * step) }
            } else {
                (0..4).map { i -> if (i == 0) value else round2(value + i * step) }
            }
        }
        val c = min(maxCenter, max(-maxCenter, centeredAt))
        return (-2..2).map { i ->
            val x = round2(c + i * step)
            if (abs(x - value) < 1e-8) value else x
        }
    }

    companion object {
        fun fromId(id: String): Control? = entries.firstOrNull { it.id == id }
    }
}

enum class LensFilter(
    val code: String,
    val label: String,
    val stops: String,
    val thirds: Int,
    val rgbHex: Int,
    val compHex: Int,
    val family: String,
    val mired: String,
    val summary: String,
    val curveNote: String,
    val density10nm: DoubleArray, // 400..700 nm, 31 samples (from FilterDataSheet.swift)
) {
    WARM_LIGHT(
        "81A", "Light warming", "⅓", 1, 0xF0E9DF, 0xFFFFF7,
        "Light balancing", "+18 mired",
        "Subtle warming glass that gently softens cool shade and overcast light without turning neutrals amber.",
        "81A has the shallowest slope of the warming series. After the fixed +⅓ stop compensation, green stays near unity while red gains slightly (+0.13 EV) and blue dips (−0.14 EV).",
        doubleArrayOf(0.186,0.183,0.171,0.154,0.138,0.126,0.119,0.113,0.109,0.106,0.105,0.102,0.100,0.095,0.089,0.085,0.083,0.082,0.082,0.081,0.077,0.072,0.065,0.060,0.058,0.057,0.057,0.055,0.054,0.053,0.050)
    ),
    WARM_MED(
        "81B", "Medium warming", "⅓", 1, 0xECE1D3, 0xFFF9EA,
        "Light balancing", "+27 mired",
        "Classic everyday warming glass sitting right between 81A and 81C. Cleans up cool open shade and overcast skies while keeping skin tones natural.",
        "81B sits at the Beer–Lambert midpoint (+27 mired nominal) between 81A and 81C. Its 0.38 EV luminous loss matches Kodak’s +⅓ stop compensation closely while pulling blue back −0.33 EV.",
        doubleArrayOf(0.265,0.262,0.244,0.221,0.194,0.175,0.162,0.155,0.150,0.146,0.144,0.142,0.139,0.133,0.121,0.116,0.113,0.112,0.111,0.108,0.100,0.089,0.080,0.074,0.070,0.068,0.067,0.064,0.061,0.059,0.056)
    ),
    WARM(
        "81C", "Warming", "⅓", 1, 0xEADAC9, 0xFFF2DF,
        "Light balancing", "+35 mired",
        "Classic stronger warming filter for deep open shade, snow, and high-altitude daylight on reversal films.",
        "81C loses 0.47 EV of raw luminous transmittance under D55, while Kodak’s fixed table adds +⅓ EV (0.33). That slight extra density remains faithfully in the render.",
        doubleArrayOf(0.336,0.3321,0.3099,0.2801,0.2429,0.2181,0.201,0.192,0.187,0.182,0.178,0.1769,0.174,0.1669,0.149,0.1429,0.14,0.1379,0.1371,0.131,0.121,0.1049,0.093,0.0859,0.0809,0.078,0.0751,0.0719,0.068,0.065,0.061)
    ),
    AMBER(
        "85B", "Amber conversion", "⅔", 2, 0xFDB47C, 0xFFDD9A,
        "Color conversion", "+131 mired",
        "Converts 5500 K daylight down to 3200 K tungsten—the classic glass for shooting CineStill 800T outdoors.",
        "85B rises steeply below 450 nm, absorbing over 98% of violet light at 400 nm (D = 1.76). Switching to Density (D) makes that short-wave wall easier to read.",
        doubleArrayOf(1.76,1.04,0.82,0.73,0.68,0.65,0.61,0.56,0.51,0.47,0.42,0.39,0.39,0.39,0.38,0.36,0.33,0.27,0.18,0.12,0.08,0.06,0.05,0.045,0.043,0.042,0.042,0.042,0.042,0.042,0.042)
    ),
    COOL_LIGHT(
        "82A", "Light cooling", "⅓", 1, 0xD6DEEA, 0xEEF6FF,
        "Light balancing", "−21 mired",
        "Gentle cooling glass for late-afternoon warmth or warming tungsten practicals slightly toward neutral.",
        "82A slopes downward toward red, passing ~82% at 450 nm and ~65% at 650 nm. With +⅓ stop compensation, blue stays nearly unchanged while red pulls back.",
        doubleArrayOf(0.096,0.092,0.088,0.085,0.084,0.087,0.091,0.096,0.102,0.108,0.115,0.122,0.129,0.135,0.137,0.139,0.143,0.146,0.146,0.144,0.145,0.151,0.161,0.172,0.181,0.187,0.19,0.19,0.191,0.192,0.19)
    ),
    COOL(
        "82B", "Cooling", "⅔", 2, 0xC3D1E5, 0xEFFFFF,
        "Light balancing", "−32 mired",
        "Stronger cooling glass at roughly twice the mired shift of 82A. Useful for neutralizing household lamps or pushing daylight crisp and cool.",
        "82B’s raw luminous loss (0.67 EV) matches its fixed +⅔ stop compensation closely. Switch to Compensated to see the curve pivot around 540 nm.",
        doubleArrayOf(0.115,0.108,0.102,0.099,0.099,0.104,0.113,0.124,0.136,0.15,0.163,0.175,0.187,0.19,0.193,0.2,0.201,0.199,0.202,0.213,0.23,0.245,0.259,0.267,0.269,0.27,0.272,0.273,0.272,0.27,0.265)
    ),
    BLUE(
        "80A", "Blue conversion", "2", 6, 0x6998DD, 0xC7FFFF,
        "Color conversion", "−131 mired",
        "Converts 3200 K tungsten up to 5500 K daylight for shooting daylight-balanced films under warm indoor lamps.",
        "80A transmits ~72% at 450 nm and ~18% at 650 nm—a two-stop spread. Under +2 stops compensation (4×), the blue layer climbs to +1.48 EV relative to unfiltered D55 white.",
        doubleArrayOf(0.19,0.16,0.14,0.13,0.13,0.145,0.17,0.2,0.235,0.27,0.32,0.37,0.415,0.46,0.5,0.54,0.57,0.59,0.61,0.64,0.66,0.68,0.7,0.72,0.735,0.735,0.72,0.715,0.725,0.75,0.745)
    );

    val compensation: String get() = "+$stops " + if (this == BLUE) "stops" else "stop"
    fun rawTransmittance(i: Int): Double = 10.0.pow(-density10nm[i]) * 100.0
    fun compTransmittance(i: Int): Double = 10.0.pow(-compDensity(i)) * 100.0
    fun compDensity(i: Int): Double = density10nm[i] - (thirds / 3.0) * kotlin.math.log10(2.0)

    companion object {
        fun fromCode(code: String?): LensFilter? = entries.firstOrNull { it.code == code }
    }
}

object FilmOptions {
    val gates = listOf(16, 24, 36, 56, 69, 90, 120, 200)
    val intervals = listOf(1.0 / 3.0, 0.5, 1.0)
    val cropPresets = listOf(
        1 to 1, 5 to 4, 4 to 3, 3 to 2, 16 to 9, 2 to 1, 65 to 24
    )
}

enum class CameraAspect(val label: String, val w: Int, val h: Int) {
    XPAN_65_24("65:24", 65, 24),
    FOUR_THREE("4:3", 4, 3),
    THREE_TWO("3:2", 3, 2),
    ONE_ONE("1:1", 1, 1),
    SIXTEEN_NINE("16:9", 16, 9);

    val ratio: Double get() = w.toDouble() / h.toDouble()
}

data class ParsedCameraShot(
    val createdMs: Long,
    val aspect: CameraAspect?,
    val stockId: String,
)

object CameraShotFilename {
    private val pattern = Regex("""^FC_(\d{8})_(\d{6})_(\d+)x(\d+)_([a-z0-9_]+)$""")

    fun parse(stem: String): ParsedCameraShot? {
        val m = pattern.matchEntire(stem) ?: return null
        val ts = "${m.groupValues[1]}_${m.groupValues[2]}"
        val date = runCatching {
            SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).apply { isLenient = false }.parse(ts)
        }.getOrNull() ?: return null
        val w = m.groupValues[3].toIntOrNull()
        val h = m.groupValues[4].toIntOrNull()
        val aspect = if (w != null && h != null) CameraAspect.entries.firstOrNull { it.w == w && it.h == h } else null
        return ParsedCameraShot(
            createdMs = date.time,
            aspect = aspect,
            stockId = m.groupValues[5],
        )
    }
}

enum class CaptureCombo(
    val label: String,
    val shortLabel: String,
    val detail: String,
    val keepRaw: Boolean,
    val saveCompanion: Boolean,
    val preferHeic: Boolean,
) {
    RAW_HEIC("RAW + HEIC", "RAW+HEIC", "Saves DNG to Library + developed HEIC print", keepRaw = true, saveCompanion = true, preferHeic = true),
    HEIC_ONLY("HEIC only", "HEIC", "Develops spectral HEIC print · discards RAW to save space", keepRaw = false, saveCompanion = true, preferHeic = true),
    RAW_JPEG("RAW + JPEG", "RAW+JPG", "Saves DNG to Library + developed JPEG print", keepRaw = true, saveCompanion = true, preferHeic = false),
    RAW_ONLY("RAW (DNG)", "RAW", "Saves uncropped DNG only · develop later in Library", keepRaw = true, saveCompanion = false, preferHeic = false);
}

object FilmStoragePaths {
    const val ROOT = "Pictures/Film Computer"
    const val ROLL = "Pictures/Film Computer/Roll"
    const val EXPORTS = "Pictures/Film Computer/Exports"
    const val CAMERA_RAW = "Pictures/Film Computer/Camera/RAW"
    const val CAMERA_DEVELOPED = "Pictures/Film Computer/Camera/Developed"
    const val DCIM_FILM_COMPUTER = "DCIM/Film Computer"
    const val DCIM_CAMERA = "DCIM/Camera"
    const val DOCS_ROOT = "Documents/Film Computer"
    const val DOCS_ROLL = "Documents/Film Computer/Roll"
    const val DOCS_CAMERA_RAW = "Documents/Film Computer/Camera/RAW"
    const val DOCS_LIBRARY = "Documents/Film Computer/Library"
    const val DOCS_EXPORTS = "Documents/Film Computer/Exports"
}

enum class DngSaveDestination(val label: String, val detail: String, val relativePath: String?) {
    PICTURES_RAW("Camera/RAW (Default)", "${FilmStoragePaths.CAMERA_RAW} · survives uninstall, no Google Photos", FilmStoragePaths.CAMERA_RAW),
    LIBRARY_ONLY("Library only", "App-internal only · saves space, prompt on uninstall", null),
    DCIM("DCIM/Film Computer", "${FilmStoragePaths.DCIM_FILM_COMPUTER} · Google Photos backs up both", FilmStoragePaths.DCIM_FILM_COMPUTER);
}

enum class PrintSaveDestination(val label: String, val detail: String, val relativePath: String) {
    CAMERA_DEVELOPED("Camera/Developed (Default)", "${FilmStoragePaths.CAMERA_DEVELOPED} · unified folder, manual backup", FilmStoragePaths.CAMERA_DEVELOPED),
    CAMERA_ROLL("Camera roll", "${FilmStoragePaths.DCIM_CAMERA} · main Camera roll, auto Google Photos", FilmStoragePaths.DCIM_CAMERA),
    FILM_COMPUTER_DCIM("DCIM/Film Computer", "${FilmStoragePaths.DCIM_FILM_COMPUTER} · separate album, auto Google Photos", FilmStoragePaths.DCIM_FILM_COMPUTER);
}

enum class ExportSaveDestination(val label: String, val shortLabel: String, val relativePath: String) {
    EXPORTS("Film Computer/Exports", "Exports", FilmStoragePaths.EXPORTS),
    CAMERA_ROLL("Camera roll", "Camera roll", FilmStoragePaths.DCIM_CAMERA),
    FILM_COMPUTER_DCIM("DCIM/Film Computer", "DCIM", FilmStoragePaths.DCIM_FILM_COMPUTER);
}

enum class ExportFormat(val label: String, val ext: String, val mime: String, val detail: String) {
    JPEG("JPEG", "jpg", "image/jpeg", "8-bit sRGB · 96%"),
    HEIC("HEIC", "heic", "image/heic", "High-efficiency · 96%"),
    PNG("PNG", "png", "image/png", "16-bit lossless sRGB"),
    TIFF("TIFF", "tif", "image/tiff", "16-bit uncompressed sRGB");
}

enum class PrintPaper(val code: String, val label: String, val badge: String) {
    ENDURA("endura", "Endura", "Endura"),
    CRYSTAL_ARCHIVE("crystal_archive", "Crystal Archive", "CA II"),
    KODAK_2383("kodak_2383", "Kodak 2383", "2383"),
    LAB_SCAN_M("lab_scan_m", "Lab Scan M", "Scan M"),
    DRUM_SCAN("drum_scan", "4×5 Drum Scan", "Drum");

    companion object {
        fun fromCode(code: String?): PrintPaper? = entries.firstOrNull { it.code == code }
    }
}

enum class LensGlassMode(val wire: String, val rawInt: Int, val title: String) {
    SUBTLE("subtle", 1, "Subtle"),
    VINTAGE("vintage", 2, "Vintage");

    companion object {
        fun fromWire(w: String?): LensGlassMode? = entries.firstOrNull { it.wire == w }
    }
}

enum class DevProcessMode(val wire: String, val rawInt: Int, val title: String) {
    PULL_1("pull_1", -1, "N−1"),
    PUSH_1("push_1", 1, "+1"),
    PUSH_2("push_2", 2, "+2");

    companion object {
        fun fromWire(w: String?): DevProcessMode? = entries.firstOrNull { it.wire == w }
    }
}

enum class SceneLightPrior(val wire: String, val rawInt: Int, val title: String) {
    TUNGSTEN("tungsten", 1, "3200K"),
    FLUORESCENT("fluorescent", 2, "FL11"),
    WARM_LED("warm_led", 3, "LED"),
    SODIUM("sodium", 4, "HP1");

    companion object {
        fun fromWire(w: String?): SceneLightPrior? = entries.firstOrNull { it.wire == w }
    }
}

enum class OutputColorSpace(val wire: String, val rawInt: Int, val title: String) {
    DISPLAY_P3("display_p3", 1, "P3"),
    EDR_2_5("edr_2_5", 2, "EDR 2.5×"),
    EDR_4_0("edr_4_0", 3, "EDR 4×");

    val isHDR: Boolean get() = this == EDR_2_5 || this == EDR_4_0

    companion object {
        fun fromWire(w: String?): OutputColorSpace? = entries.firstOrNull { it.wire == w }
    }
}

data class EnlargerBurn(
    val gradEv: Double = 0.0,
    val gradY: Double = 0.35,
    val gradFeather: Double = 0.25,
    val gradAngle: Double = 0.0,
    val radEv: Double = 0.0,
    val radX: Double = 0.5,
    val radY: Double = 0.5,
    val radRadius: Double = 0.30,
    val radFeather: Double = 0.25,
    val radInvert: Boolean = false,
) {
    val isActive: Boolean get() = abs(gradEv) > 1e-6 || abs(radEv) > 1e-6

    fun params10(): FloatArray = floatArrayOf(
        gradEv.toFloat(), gradY.toFloat(), gradFeather.toFloat(), gradAngle.toFloat(),
        radEv.toFloat(), radX.toFloat(), radY.toFloat(), radRadius.toFloat(), radFeather.toFloat(),
        if (radInvert) 1f else 0f,
    )

    companion object {
        val OFF = EnlargerBurn()
        fun valid(b: EnlargerBurn): Boolean =
            listOf(b.gradEv, b.gradY, b.gradFeather, b.gradAngle, b.radEv, b.radX, b.radY, b.radRadius, b.radFeather).all { it.isFinite() } &&
                b.gradEv in -2.0..2.0 && b.gradY in 0.0..1.0 && b.gradFeather in 0.05..0.80 && b.gradAngle in -180.0..180.0 &&
                b.radEv in -2.0..2.0 && b.radX in 0.0..1.0 && b.radY in 0.0..1.0 && b.radRadius in 0.05..1.0 && b.radFeather in 0.05..0.80
    }
}

enum class BWContrastFilter(val wire: String, val filterSlot: Int, val title: String, val shortTitle: String) {
    W8("W8", 8, "#8 Yellow", "#8 Y"),
    W21("W21", 9, "#21 Orange", "#21 O"),
    W25("W25", 10, "#25 Red", "#25 R"),
    W11("W11", 11, "#11 Green", "#11 G");

    companion object {
        fun fromWire(w: String?): BWContrastFilter? = entries.firstOrNull { it.wire == w }
    }
}

enum class BWPaperTone(val wire: String, val rawInt: Int, val title: String, val shortTitle: String) {
    NEUTRAL_FB("neutral_fb", 0, "Neutral FB", "Neutral"),
    WARMTONE_FB("warmtone_fb", 1, "Warmtone FB", "Warmtone"),
    SELENIUM_FB("selenium_fb", 2, "Selenium FB", "Selenium");

    companion object {
        fun fromWire(w: String?): BWPaperTone? = entries.firstOrNull { it.wire == w }
    }
}

data class StockAxis(
    val label: String,
    val unit: String,
    val lo: Double,
    val hi: Double,
    val origin: Double,
    val step: Double,
    val gap: Double,
)

data class StockProfile(
    val sensitivity: List<List<Double>>,
    val dyes: List<List<Double>>,
    val curves: List<List<Double>>,
    val base: List<Double>,
    val interaction: Double,
)

enum class UnderReviewCategory(val title: String) {
    COLOR_NEGATIVE("Color Negative"),
    CINEMA("Cinema"),
    REVERSAL("Reversal"),
}

data class Stock(
    val id: String,
    val name: String,
    val family: String,
    val model: String,
    val fast: String,
    val revision: String,
    val defaultPaper: String? = null,
    val underReview: Boolean = false,
    val tungsten: Boolean = false,
    val axes: Map<String, StockAxis>?,
    val baseline: StockProfile?,
    val areaModel: String?,
    val areaRevision: String?,
    val grainModel: String?,
    val grainRevision: String?,
    val grainScale: Double?,
    val lightboxMatrix: List<Double>? = null,
    val lightboxRevision: String? = null,
    val fidelityModel: String? = null,
    val fidelityFast: String? = null,
    val fidelityRevision: String? = null,
) {
    val parent: String get() = if (id == "ektachrome100") "reversal" else id
    val paper: Boolean get() = family == "Negative"
    val isBW: Boolean get() = family == "B&W"
    val isDigital: Boolean get() = id == "neutral" || id == "natural"
    val hasPaper: Boolean get() = paper || isBW
    val slide: Boolean get() = family == "Reversal"
    val instant: Boolean get() = family == "Instant"
    val supportsNegativeFidelity: Boolean get() = paper && fidelityModel != null
    val underReviewCategory: UnderReviewCategory?
        get() = if (!underReview) null
        else if (slide) UnderReviewCategory.REVERSAL
        else if (defaultPaper == "kodak_2383") UnderReviewCategory.CINEMA
        else UnderReviewCategory.COLOR_NEGATIVE
    val hasOneLightEnlarger: Boolean get() = tungsten || id == "cinestill800t"
    val usesLabTiming: Boolean get() = tungsten || id == "cinestill800t"
    val controls: List<Control>
        get() = if (isBW) listOf(Control.EXPOSURE, Control.PAPER) else Control.entries.filter { it != Control.PAPER || paper }

    fun overridePaper(selected: String?, catalog: Catalog): String? {
        if (!paper || selected == null) return null
        if (selected == (defaultPaper ?: "endura")) return null
        return if (catalog.paperModels.containsKey(selected)) selected else null
    }

    fun effectivePaper(selected: String?, catalog: Catalog): String? {
        if (!paper) return null
        return overridePaper(selected, catalog) ?: defaultPaper ?: "endura"
    }

    fun outputBadge(selected: String?, catalog: Catalog): String? =
        overridePaper(selected, catalog)?.let { PrintPaper.fromCode(it)?.badge }
}

data class VirtualStock(
    val name: String,
    val parent: String,
    val revision: String,
    val renderer: String,
    val transform: String,
    val changes: Map<String, Double>,
) {
    // Matches FilmModel.swift / Mac worker SHA-256 fingerprint.
    val fingerprint: String
        get() {
            val body = changes.keys.sorted().joinToString(",") { k ->
                val v = changes[k] ?: 0.0
                val formatted = if (v % 1.0 == 0.0) String.format(Locale.US, "%.1f", v) else v.toString()
                "\"$k\":$formatted"
            }
            return sha256Hex("$renderer$transform{$body}")
        }

    val controlsArray: DoubleArray
        get() {
            val fields = listOf("peak", "width", "shift", "contrast", "maximum", "dye", "spread", "strength")
            val out = DoubleArray(25)
            var idx = 0
            for (ch in listOf("r", "g", "b")) {
                for (key in fields) {
                    out[idx++] = changes["$ch.$key"] ?: 0.0
                }
            }
            out[24] = changes["interaction"] ?: 0.0
            return out
        }

    fun validFor(stock: Stock, catalog: Catalog): Boolean {
        val axes = stock.axes ?: return false
        if (parent != stock.parent || renderer != stock.model || revision != stock.revision) return false
        if (transform != catalog.transform && transform !in catalog.compatible) return false
        return changes.all { (k, v) ->
            val axis = axes[k] ?: return@all false
            v in axis.lo..axis.hi
        }
    }
}

data class Catalog(
    val stocks: List<Stock>,
    val raw: Set<String>,
    val compatible: List<String>,
    val lenses: List<LensFilter>,
    val lensModel: String,
    val balanceModel: String,
    val paperModels: Map<String, String>,
    val inputVersion: String,
    val transform: String,
    val slideViewModel: String = "",
    val scanImplementation: String = "",
    val fidelityModel: String = "",
    val fidelityFastModel: String = "",
    val partialHighlightModel: String = "",
    val bayerChromaCleanModel: String = "",
    val opticalLabModel: String = "",
    val displayOutputModel: String = "",
    val enlargerBurnModel: String = "",
    val bwModel: String = "",
    val cameraProfiles: Map<String, Double> = emptyMap(),
    val cameraCurves: Map<String, List<Double>> = emptyMap(),
) {
    fun stockById(id: String): Stock? = stocks.firstOrNull { it.id == id }
    fun indexOfStock(id: String): Int = stocks.indexOfFirst { it.id == id }.coerceAtLeast(0)
    fun underReviewSubgroups(): List<Pair<UnderReviewCategory, List<Pair<Int, Stock>>>> {
        val indexed = stocks.mapIndexed { i, s -> i to s }
        return UnderReviewCategory.entries.mapNotNull { category ->
            val items = indexed.filter { it.second.underReviewCategory == category }
            if (items.isEmpty()) null else category to items
        }
    }

    fun groupedStocks(): List<Pair<String, List<Pair<Int, Stock>>>> {
        val indexed = stocks.mapIndexed { i, s -> i to s }
        return listOf(
            "Negative" to indexed.filter { it.second.paper && !it.second.underReview },
            "Reversal" to indexed.filter { it.second.slide && !it.second.underReview },
            "Instant" to indexed.filter { it.second.instant && !it.second.underReview },
            "Original" to indexed.filter { it.second.id == "original" },
            "B&W Sheet · Lab" to indexed.filter { it.second.isBW },
            "Under Review" to underReviewSubgroups().flatMap { it.second },
            "Baseline" to indexed.filter { it.second.id == "natural" }.ifEmpty {
                indexed.filter { it.second.id == "neutral" }
            },
        ).filter { it.second.isNotEmpty() }
    }
}

data class FilmRoll(
    val id: String,
    val name: String,
    val createdMs: Long,
    val frames: List<String> = emptyList(),
    val recent: List<String> = emptyList(),
    val stockId: String = "negative",
)

data class LibraryIndex(
    val rolls: List<FilmRoll> = emptyList(),
    val picks: Set<String> = emptySet(),
) {
    fun nextRollName(): String {
        var n = rolls.size + 1
        while (rolls.any { it.name == String.format(Locale.US, "Roll %02d", n) }) n++
        return String.format(Locale.US, "Roll %02d", n)
    }

    fun rollFor(frameId: String): FilmRoll? = rolls.firstOrNull { frameId in it.frames }
}

data class NormRect(val x: Double, val y: Double, val w: Double, val h: Double) {
    val maxX: Double get() = x + w
    val maxY: Double get() = y + h
    fun toList(): List<Double> = listOf(x, y, w, h)
    fun isFull(): Boolean = abs(x) < 1e-6 && abs(y) < 1e-6 && abs(w - 1.0) < 1e-6 && abs(h - 1.0) < 1e-6
}

data class PixelRect(val x: Int, val y: Int, val w: Int, val h: Int)

object Framing {
    val FULL = NormRect(0.0, 0.0, 1.0, 1.0)

    fun valid(v: List<Double>?): Boolean =
        v != null && v.size == 4 && v[0] >= 0 && v[1] >= 0 && v[2] > 0 && v[3] > 0 &&
            v[0] + v[2] <= 1.0000001 && v[1] + v[3] <= 1.0000001

    fun fromList(v: List<Double>?): NormRect =
        if (valid(v)) NormRect(v!![0], v[1], v[2], v[3]) else FULL

    fun pixels(crop: List<Double>?, width: Int, height: Int): PixelRect {
        val r = fromList(crop)
        val x = min(width - 1, round(r.x * width).toInt()).coerceAtLeast(0)
        val y = min(height - 1, round(r.y * height).toInt()).coerceAtLeast(0)
        val w = min(width - x, max(1, round(r.w * width).toInt()))
        val h = min(height - y, max(1, round(r.h * height).toInt()))
        return PixelRect(x, y, w, h)
    }

    // ratio = desired (width / height) divided by source (width / height)
    fun fitted(normalizedRatio: Double): NormRect {
        val w = min(1.0, normalizedRatio)
        val h = min(1.0, 1.0 / normalizedRatio)
        return NormRect((1.0 - w) / 2.0, (1.0 - h) / 2.0, w, h)
    }

    fun cropForAspect(sourceW: Int, sourceH: Int, targetAspect: Double): List<Double>? {
        if (sourceW <= 0 || sourceH <= 0) return null
        val srcAspect = sourceW.toDouble() / sourceH.toDouble()
        val rect = fitted(targetAspect / srcAspect)
        return if (rect.isFull()) null else rect.toList()
    }

    /**
     * Match the viewfinder mask: 65:24 is always a wide horizontal panoramic strip;
     * other ratios (4:3, 3:2, 1:1, 16:9) follow the captured frame orientation.
     */
    fun cameraShotCrop(sourceW: Int, sourceH: Int, aspect: CameraAspect): List<Double>? {
        val targetRatio = when {
            aspect == CameraAspect.XPAN_65_24 -> aspect.ratio
            sourceW >= sourceH -> aspect.ratio
            else -> 1.0 / aspect.ratio
        }
        return cropForAspect(sourceW, sourceH, targetRatio)
    }

    fun cameraCrop(data: IntArray): List<Double>? {
        if (data.size != 14) return null
        val h = data[0].toDouble()
        val w = data[1].toDouble()
        val flip = data[4]
        if (w <= 0 || h <= 0) return null
        var r = FULL
        for (i in listOf(10, 6)) {
            if (data[i] < 65535 && data[i + 1] < 65535 && data[i + 2] > 0 && data[i + 3] > 0) {
                val x0 = max(0.0, (data[i] - data[3]) / w)
                val y0 = max(0.0, (data[i + 1] - data[2]) / h)
                val x1 = min(1.0, (data[i] - data[3] + data[i + 2]) / w)
                val y1 = min(1.0, (data[i + 1] - data[2] + data[i + 3]) / h)
                if (x1 > x0 && y1 > y0) {
                    r = NormRect(x0, y0, x1 - x0, y1 - y0)
                    break
                }
            }
        }
        if (r == FULL && data[5] in 99..10000) {
            val ratio = (data[5] / 1000.0) * h / w
            if (abs(ratio - 1.0) > 0.02) r = fitted(ratio)
        }
        if (r.isFull()) return null
        if (flip and 1 != 0) r = r.copy(x = 1.0 - r.maxX)
        if (flip and 2 != 0) r = r.copy(y = 1.0 - r.maxY)
        if (flip and 4 != 0) r = NormRect(r.y, r.x, r.h, r.w)
        return r.toList()
    }
}

data class Decision(
    val delta: Map<String, Double> = emptyMap(),
    val reason: String = "Only your settings are active.",
    val status: String = "manual",
    val source: String = "scene",
    val gain: Double = 0.0,
    val risk: Double = 0.0,
)

data class Finish(
    val grain: Double = 1.0,
    val halation: Double = 1.0,
    val diffusion: Double = 1.0,
    val gateMm: Double = 36.0,
    val seed: Long = 137L,
)

enum class IntentMode(val wire: String, val title: String) {
    AUTO("auto", "Auto"),
    PRESERVE("preserve", "Preserve"),
    PORTRAIT("portrait", "Portrait"),
    LOW_KEY("low-key", "Low Key"),
    HIGH_KEY("high-key", "High Key"),
    SILHOUETTE("silhouette", "Silhouette");

    companion object {
        fun fromWire(w: String?): IntentMode = entries.firstOrNull { it.wire == w } ?: AUTO
    }
}

data class CropGeometry(
    val rotate: Int = 0,
    val flipH: Boolean = false,
    val flipV: Boolean = false,
    val angle: Double = 0.0,
) {
    val isIdentity: Boolean
        get() = rotate == 0 && !flipH && !flipV && abs(angle) < 1e-6

    fun canonical(): CropGeometry? {
        var r = ((rotate % 360) + 360) % 360
        if (r !in setOf(0, 90, 180, 270)) r = 0
        var fh = flipH
        var fv = flipV
        if (fh && fv) {
            r = (r + 180) % 360
            fh = false
            fv = false
        }
        val a = angle.coerceIn(-45.0, 45.0).let { if (abs(it) < 1e-6) 0.0 else round(it * 10000.0) / 10000.0 }
        val g = CropGeometry(r, fh, fv, a)
        return if (g.isIdentity) null else g
    }

    companion object {
        fun valid(g: CropGeometry): Boolean =
            g.rotate in setOf(0, 90, 180, 270) && g.angle.isFinite() && abs(g.angle) <= 45.0001
    }
}

enum class RAWExposure(val wire: String, val title: String) {
    CAMERA("camera", "Camera Exposure"),
    LINEAR("linear", "Linear RAW");

    fun caption(auto: Boolean, cameraEV: Double?, toneCurve: Boolean = false): String {
        if (auto) return "Auto meters the scene before your manual adjustment."
        if (this == LINEAR) return "0 EV uses the linear RAW levels."
        if (!toneCurve && cameraEV == 0.0) return "No profile gain for this file. 0 EV matches Linear RAW."
        return "0 EV uses the camera profile. The film determines the final look."
    }

    fun details(auto: Boolean, cameraEV: Double?, compensation: Double?, toneCurve: Boolean = false): String {
        fun ev(value: Double): String = if (abs(value) < 0.005) "0 EV" else String.format(Locale.US, "%+.2f EV", value)
        val lines = mutableListOf<String>()
        if (compensation != null && compensation.isFinite()) {
            lines += "In-camera compensation ${ev(compensation)} is already in the capture."
        }
        when {
            auto -> lines += "Auto replaces the selected RAW setting."
            this == LINEAR -> lines += "RAW profile gain 0 EV."
            toneCurve -> lines += "The X2D 100C tone curve applies before film exposure."
            cameraEV != null -> lines += "RAW profile gain ${ev(cameraEV)} before film."
            else -> lines += "Reading the camera profile…"
        }
        return lines.joinToString("\n")
    }

    companion object {
        const val CURRENT_PROFILE_VERSION = 2
        fun fromWire(wire: String?): RAWExposure? = entries.firstOrNull { it.wire == wire }
    }
}

data class CameraExposure(
    val legacyEV: Double = 0.0,
    val curve: List<Double>? = null,
) {
    // The calibrated tone curve replaces the old flat exposure gain.
    val anchor: Double get() = if (curve == null) legacyEV else 0.0

    companion object {
        fun resolve(extension: String, cameraMakeModel: String?, dngEV: Double, catalog: Catalog): CameraExposure {
            val ext = extension.lowercase(Locale.US)
            val key = if (!cameraMakeModel.isNullOrBlank()) "$ext/${cameraMakeModel.lowercase(Locale.US)}" else null
            if (ext == "dng") {
                val safeDng = if (dngEV.isFinite() && abs(dngEV) <= 8.0) dngEV else 0.0
                val profEv = key?.let { catalog.cameraProfiles[it] } ?: 0.0
                val total = profEv + safeDng
                return CameraExposure(
                    legacyEV = if (total.isFinite() && abs(total) <= 8.0) total else 0.0,
                    curve = null,
                )
            }
            if (key == null) return CameraExposure()
            return CameraExposure(
                legacyEV = catalog.cameraProfiles[key] ?: 0.0,
                curve = catalog.cameraCurves[key],
            )
        }
    }
}

const val CURRENT_RAW_NOISE_VERSION = 2

data class Edit(
    val crop: List<Double>? = null,
    val geometry: CropGeometry? = null,
    val intent: IntentMode = IntentMode.AUTO,
    val subject: List<Double>? = null,
    val finish: Finish = Finish(),
    val filter81c: Boolean = false,
    val lensFilter: LensFilter? = null,
    val areaGrain: Boolean = true,
    val wideTIFF: Boolean = true,
    val oneLight: Boolean = false,
    val autoExposure: Boolean = false,
    val rawExposure: RAWExposure = RAWExposure.CAMERA,
    val rawProfileVersion: Int = RAWExposure.CURRENT_PROFILE_VERSION,
    val rawBradford: Boolean = true,
    val rawChromaClean: Boolean = true,
    val rawNoiseVersion: Int = if (rawChromaClean) CURRENT_RAW_NOISE_VERSION else 1,
    val lensShading: Double = 0.0,
    val recipeAnchor: Double? = null,
    val paper: String? = null,
    val stockGrain: Boolean = false,
    val highlightRecovery: Boolean = true,
    val asymmetricDir: Boolean = true,
    val twoPopGrain: Boolean = true,
    val bayerChromaClean: Boolean = true,
    val chemicalAcutance: Boolean = false,
    val lensGlass: LensGlassMode? = null,
    val devProcess: DevProcessMode? = null,
    val sceneLight: SceneLightPrior? = null,
    val outputSpace: OutputColorSpace? = null,
    val enlargerBurn: EnlargerBurn? = null,
    val bwFilter: BWContrastFilter? = null,
    val bwGrade: Double? = null,
    val bwTone: BWPaperTone? = null,
    val bwSplitSoft: Double? = null,
    val bwSplitHard: Double? = null,
    val virtual: VirtualStock? = null,
    val frozen: Decision? = null,
    val index: Int = 0,
    val individualStock: Boolean = false,
    val assisted: Boolean = true,
    val manual: Map<Control, Double> = emptyMap(),
    val pins: Set<Control> = emptySet(),
    val slideView: String = "lab_scan",
    val scans: Map<String, ScanFinish> = emptyMap(),
) {
    fun supportsScan(stock: Stock): Boolean = stock.paper || stock.isBW || (stock.slide && slideView == "lab_scan")

    fun scanOutputId(stock: Stock): String = when {
        stock.paper -> PrintPaper.fromCode(paper)?.code ?: stock.defaultPaper ?: "endura"
        stock.isBW -> "bw"
        stock.slide -> slideView
        stock.instant -> "instant"
        else -> stock.id
    }

    fun activeEnlargerBurn(stock: Stock): EnlargerBurn? =
        if (stock.hasPaper && enlargerBurn?.isActive == true) enlargerBurn else null

    fun effectiveBWGrade(): Double = bwGrade ?: 2.0
    fun isBWSplitGrade(stock: Stock): Boolean = stock.isBW && (bwSplitSoft != null || bwSplitHard != null)
    fun activeBWFilter(stock: Stock): BWContrastFilter? = if (stock.isBW) bwFilter else null
    fun activeBWTone(stock: Stock): BWPaperTone? =
        if (stock.isBW && bwTone != null && bwTone != BWPaperTone.NEUTRAL_FB) bwTone else null
    fun activeOutputSpace(stock: Stock): OutputColorSpace? = if (stock.id != "neutral") outputSpace else null

    fun scanStockKey(stock: Stock): String {
        virtual?.let { return "virtual:${it.fingerprint}" }
        val grain = when {
            stockGrain -> "stock"
            areaGrain -> "area"
            else -> "point"
        }
        return "${stock.id}:$grain"
    }

    // The selected output is derived from the current edit. Switching stock or paper
    // therefore never needs to overwrite the previous output's finish.
    fun scanStorageKey(stock: Stock): String = "${scanStockKey(stock)}::${scanOutputId(stock)}"

    fun activeScan(stock: Stock): ScanFinish =
        if (supportsScan(stock)) scans[scanStorageKey(stock)] ?: ScanFinish.identity else ScanFinish.identity

    fun withScan(stock: Stock, finish: ScanFinish): Edit {
        if (!supportsScan(stock)) return this
        val key = scanStorageKey(stock)
        return copy(scans = if (finish.isIdentity) scans - key else scans + (key to finish))
    }

    fun cameraExposure(frame: Frame, catalog: Catalog): CameraExposure {
        if (!frame.isRaw(catalog) || autoExposure || rawExposure != RAWExposure.CAMERA) return CameraExposure()
        val resolved = if (frame.cameraModel != null) {
            CameraExposure.resolve(frame.extension, frame.cameraModel, frame.dngBaselineEV ?: 0.0, catalog)
        } else {
            CameraExposure(legacyEV = frame.cameraEV ?: 0.0, curve = frame.cameraCurve)
        }
        return CameraExposure(
            legacyEV = resolved.legacyEV,
            curve = if (rawProfileVersion == RAWExposure.CURRENT_PROFILE_VERSION) resolved.curve else null,
        )
    }

    // Auto replaces the camera baseline. A null anchor requests a fresh meter.
    // Preserve an imported recipe's exact anchor across unrelated edits.
    fun inputAnchor(frame: Frame, catalog: Catalog): Double? {
        if (!frame.isRaw(catalog)) return 0.0
        if (autoExposure) {
            if (recipeAnchor != null) return recipeAnchor
            return if (!daylightGate(catalog) && frame.defaultAutoExposure) frame.anchor else null
        }
        return if (rawExposure == RAWExposure.LINEAR) 0.0 else recipeAnchor ?: cameraExposure(frame, catalog).anchor
    }

    fun daylightGate(catalog: Catalog) = oneLight || catalog.stocks.getOrNull(index)?.usesLabTiming == true

    fun withAutoExposure(enabled: Boolean) = copy(autoExposure = enabled, recipeAnchor = null, frozen = null)

    fun selectRawExposure(mode: RAWExposure) = copy(
        rawExposure = mode,
        rawProfileVersion = if (mode == RAWExposure.CAMERA) RAWExposure.CURRENT_PROFILE_VERSION else rawProfileVersion,
        recipeAnchor = null,
        frozen = null,
    )

    fun resetRawExposure() = copy(
        rawExposure = RAWExposure.CAMERA,
        rawProfileVersion = RAWExposure.CURRENT_PROFILE_VERSION,
        autoExposure = false,
        manual = if (offset(Control.EXPOSURE) != 0.0) manual + (Control.EXPOSURE to 0.0) else manual,
        recipeAnchor = null,
        frozen = null,
    )

    // Only local library edits pass through this migration. Recipe replay
    // assigns the original baseline explicitly, including for older recipes.
    fun migrateRawExposure(isSlide: Boolean, hasSavedAutoExposure: Boolean): Edit {
        var next = copy(rawExposure = RAWExposure.CAMERA, recipeAnchor = null, frozen = null)
        if (hasSavedAutoExposure) return next
        next = next.copy(autoExposure = false)
        if (intent == IntentMode.AUTO && subject == null && pins.isEmpty() && !isSlide) {
            next = next.copy(assisted = false)
        }
        return next
    }

    // A saved exposure adjustment or replay was made against the old gain.
    // Upgrade only untouched Camera Exposure settings, leaving the edit intact.
    fun migrateRawProfile(): Edit {
        val untouched = rawExposure == RAWExposure.CAMERA && !autoExposure &&
            offset(Control.EXPOSURE) == 0.0 && Control.EXPOSURE !in pins &&
            frozen == null && recipeAnchor == null
        return copy(rawProfileVersion = if (untouched) RAWExposure.CURRENT_PROFILE_VERSION else 1)
    }

    fun captureOffsets(shotEv: Float, isRaw: Boolean): Map<Control, Double> {
        // Camera2 already applied the dial to the DNG. Only a fresh meter cancels that bias.
        if ((isRaw && !autoExposure) || kotlin.math.abs(shotEv) < 0.05f) return manual
        return manual + (Control.EXPOSURE to shotEv.toDouble().coerceIn(-2.0, 2.0))
    }

    val lens: LensFilter? get() = if (filter81c) LensFilter.WARM else lensFilter

    fun withLens(newLens: LensFilter?): Edit =
        if (newLens == LensFilter.WARM) copy(filter81c = true, lensFilter = null)
        else copy(filter81c = false, lensFilter = newLens)

    fun offset(c: Control): Double = manual[c] ?: 0.0

    fun contribution(c: Control, decision: Decision?): Double =
        if (assisted && c !in pins) (decision?.delta?.get(c.id) ?: 0.0) else 0.0

    fun total(c: Control, decision: Decision?): Double = offset(c) + contribution(c, decision)

    private val useStockGrain: Boolean get() = stockGrain && virtual == null

    private fun fidelityEligible(stock: Stock): Boolean =
        areaGrain && !useStockGrain && stock.supportsNegativeFidelity

    fun useHighlightRecovery(stock: Stock): Boolean = fidelityEligible(stock) && highlightRecovery
    fun useAsymmetricDir(stock: Stock): Boolean = fidelityEligible(stock) && asymmetricDir
    fun useTwoPopGrain(stock: Stock): Boolean = fidelityEligible(stock) && twoPopGrain
    // Preserve the versioned negative flag for legacy stock identity and recipes.
    fun useBayerChromaClean(stock: Stock): Boolean = fidelityEligible(stock) && bayerChromaClean
    // Only a versioned input switch can opt into adaptive denoising.
    // Older negative revisions retain their original chroma-only eligibility.
    fun rawNoiseMode(stock: Stock?): Int = when {
        rawChromaClean -> rawNoiseVersion
        stock != null && useBayerChromaClean(stock) -> 1
        else -> 0
    }
    fun useRawChromaClean(stock: Stock?): Boolean = rawNoiseMode(stock) != 0
    fun useFullFidelity(stock: Stock): Boolean =
        useAsymmetricDir(stock) && useTwoPopGrain(stock) && useHighlightRecovery(stock) && useBayerChromaClean(stock)
    fun useAnyFidelity(stock: Stock): Boolean =
        useAsymmetricDir(stock) || useTwoPopGrain(stock) || useHighlightRecovery(stock) || useBayerChromaClean(stock)

    fun areaScale(stock: Stock): Double {
        if (useStockGrain) return stock.grainScale ?: 0.0
        return if (areaGrain && stock.areaModel != null) 1.0 else 0.0
    }

    fun stockName(catalog: Catalog): String =
        virtual?.name ?: catalog.stocks.getOrNull(index)?.name ?: "Portra 400"

    private fun applyFidelityHash(base: String, stock: Stock, catalog: Catalog): String {
        if (!fidelityEligible(stock)) return base
        var out = base
        val nf = catalog.fidelityModel
        if (asymmetricDir) out = sha256Hex(out + nf + "asym-dir-v1")
        if (twoPopGrain) out = sha256Hex(out + nf + "two-pop-grain-v1")
        if (highlightRecovery) out = sha256Hex(out + catalog.partialHighlightModel + "partial-highlight-v2")
        if (bayerChromaClean) out = sha256Hex(out + catalog.bayerChromaCleanModel + "bayer-chroma-clean-v1")
        return out
    }

    private fun baseModel(stock: Stock, catalog: Catalog): String {
        val v = virtual
        if (v != null) {
            val area = stock.areaModel
            return if (areaGrain && area != null) sha256Hex(v.fingerprint + applyFidelityHash(area, stock, catalog))
            else v.fingerprint
        }
        val base = when {
            useStockGrain -> stock.grainModel ?: stock.model
            areaGrain -> stock.areaModel ?: stock.model
            else -> stock.model
        }
        return applyFidelityHash(base, stock, catalog)
    }

    fun model(stock: Stock, catalog: Catalog, sceneWB: DoubleArray? = null): String {
        var digest = baseModel(stock, catalog)
        val extraFilter: LensFilter? = when {
            stock.isDigital -> null
            stock.slide -> lensFilter
            else -> lens
        }
        if (extraFilter != null) {
            digest = sha256Hex(digest + catalog.lensModel + extraFilter.code)
        }
        if (oneLight && stock.hasOneLightEnlarger) {
            digest = sha256Hex(digest + catalog.balanceModel + "one_light")
        } else if (!oneLight && stock.usesLabTiming && sceneWB != null && sceneWB.size == 3 && sceneWB.all { it.isFinite() }) {
            val tag = String.format(Locale.US, "timed:%.6f,%.6f,%.6f", sceneWB[0], sceneWB[1], sceneWB[2])
            digest = sha256Hex(digest + catalog.balanceModel + tag)
        }
        val activePaper = stock.overridePaper(paper, catalog)
        if (activePaper != null) {
            val pm = catalog.paperModels[activePaper]
            if (pm != null) digest = sha256Hex(digest + pm + activePaper)
        }
        if (stock.slide && slideView == "lightbox") {
            digest = sha256Hex(digest + catalog.slideViewModel + "lightbox")
        }
        if (!stock.isDigital) {
            val opt = catalog.opticalLabModel
            if (chemicalAcutance) digest = sha256Hex(digest + opt + "chemical-acutance-v1")
            lensGlass?.let { digest = sha256Hex(digest + opt + "lens-glass-${it.wire}-v1") }
            devProcess?.let { digest = sha256Hex(digest + opt + "dev-process-${it.wire}-v1") }
            sceneLight?.let { digest = sha256Hex(digest + opt + "scene-light-${it.wire}-v1") }
            outputSpace?.let { digest = sha256Hex(digest + catalog.displayOutputModel + "output-space-${it.wire}-v1") }
            if (activeEnlargerBurn(stock) != null) {
                digest = sha256Hex(digest + catalog.enlargerBurnModel + "enlarger-burn-v1")
            }
            if (stock.isBW) {
                val bw = catalog.bwModel
                bwFilter?.let { digest = sha256Hex(digest + bw + "bw-filter-${it.wire}-v1") }
                if (isBWSplitGrade(stock)) {
                    val ss = bwSplitSoft ?: 0.0
                    val sh = bwSplitHard ?: 0.0
                    digest = sha256Hex(digest + bw + String.format(Locale.US, "bw-split-%.3f-%.3f-v1", ss, sh))
                } else {
                    val bg = bwGrade
                    if (bg != null && abs(bg - 2.0) > 1e-6) {
                        digest = sha256Hex(digest + bw + String.format(Locale.US, "bw-grade-%.2f-v1", bg))
                    }
                }
                activeBWTone(stock)?.let { digest = sha256Hex(digest + bw + "bw-tone-${it.wire}-v1") }
            }
        } else if (stock.id == "natural") {
            outputSpace?.let { digest = sha256Hex(digest + catalog.displayOutputModel + "output-space-${it.wire}-v1") }
        }
        return digest
    }

    fun revision(stock: Stock, catalog: Catalog, sceneWB: DoubleArray? = null): String {
        val v = virtual
        if (v != null) return "${v.revision}-virtual-${model(stock, catalog, sceneWB).take(12)}"
        if (stock.slide && slideView == "lightbox") stock.lightboxRevision?.let { return it }
        if (fidelityEligible(stock)) {
            if (useFullFidelity(stock) && stock.fidelityRevision != null) return stock.fidelityRevision
            if (useAnyFidelity(stock)) return "${stock.parent}-unregistered-${baseModel(stock, catalog).take(12)}"
        }
        if (useStockGrain) return stock.grainRevision ?: stock.revision
        return if (areaGrain) stock.areaRevision ?: stock.revision else stock.revision
    }

    fun clearFrozenOnMeterChange(): Edit = copy(frozen = null)
}

data class Frame(
    val id: String,
    val name: String,
    val file: String,
    val width: Int,
    val height: Int,
    val anchor: Double,
    val createdMs: Long,
    val initialCrop: List<Double>? = null,
    val sourceUri: String? = null,
    val sourceRelativePath: String? = null,
    val sourceSize: Long = 0L,
    val defaultAutoExposure: Boolean = false,
    val cameraEV: Double? = null,
    val cameraCurve: List<Double>? = null,
    val cameraModel: String? = null,
    val dngBaselineEV: Double? = null,
    val defaultRawChromaClean: Boolean = true,
    val defaultRawNoiseVersion: Int = if (defaultRawChromaClean) CURRENT_RAW_NOISE_VERSION else 1,
) {
    val extension: String get() = file.substringAfterLast('.', "").lowercase(Locale.US)
    val externalDisplayName: String get() = "$name.$extension"
    val cameraExposureEV: Double get() = CameraExposure(legacyEV = cameraEV ?: 0.0, curve = cameraCurve).anchor
    fun isRaw(catalog: Catalog): Boolean = extension in catalog.raw
    fun freshEdit(catalog: Catalog, index: Int = 0) = Edit(
        index = index, crop = initialCrop, assisted = !isRaw(catalog),
        rawBradford = isRaw(catalog), rawChromaClean = isRaw(catalog),
    )
    // Frames imported without a separate edit file retain their import-time default.
    fun initialEdit(catalog: Catalog, index: Int): Edit =
        freshEdit(catalog, index).copy(
            rawChromaClean = defaultRawChromaClean && isRaw(catalog),
            rawNoiseVersion = if (defaultRawChromaClean && isRaw(catalog)) defaultRawNoiseVersion else 1,
        )
    val aspect: Double get() = if (height > 0) width.toDouble() / height.toDouble() else 1.5
    val megapixels: Double get() = (width.toDouble() * height.toDouble()) / 1_000_000.0
}
