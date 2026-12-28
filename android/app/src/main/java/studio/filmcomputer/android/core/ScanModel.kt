package studio.filmcomputer.android.core

import org.json.JSONObject
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

// Declaration order is shared with native/ScanModel.swift and the renderer's 28-float ABI.
enum class ScanControl(
    val title: String,
    val low: Double,
    val high: Double,
    val fineStep: Double,
    val stripStep: Double,
    val resetValue: Double,
    internal val read: (ScanFinish) -> Double,
    val shortTitle: String = title,
) {
    EXPOSURE("Digital Exposure", -3.0, 3.0, 0.01, 0.50, 0.0, ScanFinish::exposure, "Digital EV"),
    MIDTONES("Midtones", -100.0, 100.0, 1.0, 20.0, 0.0, ScanFinish::midtones),
    CONTRAST("Contrast", -100.0, 100.0, 1.0, 20.0, 0.0, ScanFinish::contrast),
    SHADOWS("Shadows", -100.0, 100.0, 1.0, 20.0, 0.0, ScanFinish::shadows),
    HIGHLIGHTS("Highlights", -100.0, 100.0, 1.0, 20.0, 0.0, ScanFinish::highlights),
    BLACK_CLIP("Black clip", 0.0, 20.0, 0.5, 2.5, 0.0, ScanFinish::blackClip),
    WHITE_CLIP("White clip", 80.0, 200.0, 0.5, 10.0, 100.0, ScanFinish::whiteClip),
    BLACKS("Blacks", 0.0, 20.0, 0.5, 2.5, 0.0, ScanFinish::blacks),
    WHITES("Whites", 80.0, 100.0, 0.5, 2.5, 100.0, ScanFinish::whites),
    SHADOW_ROLLOFF("Shadow roll-off", 0.0, 100.0, 1.0, 15.0, 0.0, ScanFinish::shadowRolloff, "Sh. roll"),
    HIGHLIGHT_ROLLOFF("Highlight roll-off", 0.0, 100.0, 1.0, 15.0, 0.0, ScanFinish::highlightRolloff, "Hi. roll"),
    WARMTH("Digital Warmth", -0.60, 0.60, 0.01, 0.10, 0.0, ScanFinish::warmth, "Warmth"),
    TINT("Digital Tint", -0.45, 0.45, 0.01, 0.05, 0.0, ScanFinish::tint, "Tint"),
    SATURATION("Saturation", 0.0, 200.0, 1.0, 20.0, 100.0, ScanFinish::saturation),
    SHADOWS_WARMTH("Shadow warmth", -0.60, 0.60, 0.01, 0.10, 0.0, ScanFinish::shadowsWarmth, "Sh. warmth"),
    SHADOWS_TINT("Shadow tint", -0.45, 0.45, 0.01, 0.05, 0.0, ScanFinish::shadowsTint, "Sh. tint"),
    MIDTONES_WARMTH("Midtone warmth", -0.60, 0.60, 0.01, 0.10, 0.0, ScanFinish::midtonesWarmth, "Mid warmth"),
    MIDTONES_TINT("Midtone tint", -0.45, 0.45, 0.01, 0.05, 0.0, ScanFinish::midtonesTint, "Mid tint"),
    HIGHLIGHTS_WARMTH("Highlight warmth", -0.60, 0.60, 0.01, 0.10, 0.0, ScanFinish::highlightsWarmth, "Hi. warmth"),
    HIGHLIGHTS_TINT("Highlight tint", -0.45, 0.45, 0.01, 0.05, 0.0, ScanFinish::highlightsTint, "Hi. tint"),
    SHADOW_END("Shadow range", 0.05, 0.60, 0.01, 0.05, 0.30, ScanFinish::shadowEnd, "Sh. end"),
    HIGHLIGHT_START("Highlight range", 0.40, 0.95, 0.01, 0.05, 0.70, ScanFinish::highlightStart, "Hi. start"),
    FEATHER("Range feather", 0.02, 0.35, 0.01, 0.04, 0.15, ScanFinish::feather, "Feather"),
    SHARPEN_AMOUNT("Edge sharpening", 0.0, 100.0, 1.0, 15.0, 0.0, ScanFinish::sharpenAmount, "Sharpen"),
    SHARPEN_RADIUS("Sharpen radius", 0.4, 4.0, 0.1, 0.5, 1.2, ScanFinish::sharpenRadius, "Radius"),
    SHARPEN_THRESHOLD("Sharpen threshold", 0.0, 0.25, 0.005, 0.03, 0.02, ScanFinish::sharpenThreshold, "Threshold"),
    GRAIN_SMOOTH("Grain smoothing", 0.0, 100.0, 1.0, 15.0, 0.0, ScanFinish::grainSmooth, "Grain"),
    CHROMA_SMOOTH("Chroma smoothing", 0.0, 100.0, 1.0, 15.0, 0.0, ScanFinish::chromaSmooth, "Chroma");

    val id: String = name.lowercase(Locale.ROOT)
    val group: String get() = when {
        this in toneFields -> "Tone"
        this in colorFields -> "Color"
        else -> "Detail"
    }

    val axisEndLabels: Pair<String, String>? get() = when (this) {
        WARMTH, SHADOWS_WARMTH, MIDTONES_WARMTH, HIGHLIGHTS_WARMTH -> "Cool" to "Warm"
        TINT, SHADOWS_TINT, MIDTONES_TINT, HIGHLIGHTS_TINT -> "Green" to "Magenta"
        SATURATION -> "Grayscale" to "Vivid"
        else -> null
    }

    val unit: String get() = when (this) {
        EXPOSURE -> "EV"
        BLACK_CLIP, WHITE_CLIP, BLACKS, WHITES, SATURATION -> "%"
        SHARPEN_RADIUS -> "px"
        else -> ""
    }

    fun clamp(value: Double): Double {
        val bounded = if (value.isFinite()) value.coerceIn(low, high) else resetValue
        val scale = 1.0 / fineStep
        // Swift rounds halfway values away from zero.
        val magnitude = floor(abs(bounded * scale) + 0.5) / scale
        return if (magnitude == 0.0) 0.0 else if (bounded < 0) -magnitude else magnitude
    }

    fun format(value: Double, compact: Boolean = false): String {
        val pattern = when (this) {
            EXPOSURE, WARMTH, TINT, SHADOWS_WARMTH, SHADOWS_TINT,
            MIDTONES_WARMTH, MIDTONES_TINT, HIGHLIGHTS_WARMTH, HIGHLIGHTS_TINT -> "%+.2f"
            MIDTONES, CONTRAST, SHADOWS, HIGHLIGHTS -> "%+.0f"
            BLACK_CLIP, WHITE_CLIP, BLACKS, WHITES, SHARPEN_RADIUS -> "%.1f"
            SHADOW_END, HIGHLIGHT_START, FEATHER -> "%.2f"
            SHARPEN_THRESHOLD -> "%.3f"
            else -> "%.0f"
        }
        val digits = String.format(Locale.US, pattern, if (abs(value) < 1e-9) 0.0 else value)
        return when {
            compact || unit.isEmpty() -> digits
            unit == "%" -> "$digits%"
            else -> "$digits $unit"
        }
    }

    fun stops(center: Double, finish: ScanFinish = ScanFinish.identity): List<Double> {
        val half = 2 * stripStep
        val adjusted = when (this) {
            SHADOW_END -> min(center, finish.highlightStart - 0.05 - half)
            HIGHLIGHT_START -> max(center, finish.shadowEnd + 0.05 + half)
            else -> center
        }.coerceIn(low + half, high - half)
        return (-2..2).map { clamp(adjusted + it * stripStep) }
    }

    fun alignCenter(currentCenter: Double, value: Double): Double {
        val half = 2 * stripStep
        val center = currentCenter.coerceIn(low + half, high - half)
        return if (abs(value - center) > 1.5 * stripStep) value.coerceIn(low + half, high - half) else center
    }

    companion object {
        val toneFields = entries.slice(EXPOSURE.ordinal..HIGHLIGHT_ROLLOFF.ordinal)
        val colorFields = entries.slice(WARMTH.ordinal..FEATHER.ordinal)
        val detailFields = entries.slice(SHARPEN_AMOUNT.ordinal..CHROMA_SMOOTH.ordinal)
        val tonePrimaryControls = toneFields.take(5)
        val toneAdvancedControls = toneFields.drop(5)
        val colorGlobalControls = colorFields.take(3)
        val colorRangeControls = colorFields.takeLast(3)
        val detailControls = detailFields
    }
}

data class ScanFinish(
    val exposure: Double = 0.0,
    val midtones: Double = 0.0,
    val contrast: Double = 0.0,
    val shadows: Double = 0.0,
    val highlights: Double = 0.0,
    val blackClip: Double = 0.0,
    val whiteClip: Double = 100.0,
    val blacks: Double = 0.0,
    val whites: Double = 100.0,
    val shadowRolloff: Double = 0.0,
    val highlightRolloff: Double = 0.0,
    val warmth: Double = 0.0,
    val tint: Double = 0.0,
    val saturation: Double = 100.0,
    val shadowsWarmth: Double = 0.0,
    val shadowsTint: Double = 0.0,
    val midtonesWarmth: Double = 0.0,
    val midtonesTint: Double = 0.0,
    val highlightsWarmth: Double = 0.0,
    val highlightsTint: Double = 0.0,
    val shadowEnd: Double = 0.30,
    val highlightStart: Double = 0.70,
    val feather: Double = 0.15,
    val sharpenAmount: Double = 0.0,
    val sharpenRadius: Double = 1.2,
    val sharpenThreshold: Double = 0.02,
    val grainSmooth: Double = 0.0,
    val chromaSmooth: Double = 0.0,
) {
    val hasToneCurve: Boolean get() =
        midtones != 0.0 || contrast != 0.0 || shadows != 0.0 || highlights != 0.0 ||
            blackClip != 0.0 || whiteClip != 100.0 || blacks != 0.0 || whites != 100.0 ||
            shadowRolloff != 0.0 || highlightRolloff != 0.0
    val hasTonalColor: Boolean get() =
        shadowsWarmth != 0.0 || shadowsTint != 0.0 || midtonesWarmth != 0.0 ||
            midtonesTint != 0.0 || highlightsWarmth != 0.0 || highlightsTint != 0.0
    val hasDetail: Boolean get() = sharpenAmount > 0.0 || grainSmooth > 0.0 || chromaSmooth > 0.0
    val hasToneChanges: Boolean get() = exposure != 0.0 || hasToneCurve
    val hasColorChanges: Boolean get() = warmth != 0.0 || tint != 0.0 || saturation != 100.0 || hasTonalColor
    val hasDetailChanges: Boolean get() = hasDetail
    val isIdentity: Boolean get() = !hasToneChanges && !hasColorChanges && !hasDetail

    fun value(control: ScanControl): Double = control.read(this)

    fun params(): FloatArray = FloatArray(ScanControl.entries.size) { value(ScanControl.entries[it]).toFloat() }

    fun with(control: ScanControl, value: Double): ScanFinish {
        val v = control.clamp(value)
        return replacing(control, when (control) {
            ScanControl.SHADOW_END -> min(v, highlightStart - 0.05)
            ScanControl.HIGHLIGHT_START -> max(v, shadowEnd + 0.05)
            else -> v
        })
    }

    private fun replacing(control: ScanControl, value: Double): ScanFinish = when (control) {
        ScanControl.EXPOSURE -> copy(exposure = value)
        ScanControl.MIDTONES -> copy(midtones = value)
        ScanControl.CONTRAST -> copy(contrast = value)
        ScanControl.SHADOWS -> copy(shadows = value)
        ScanControl.HIGHLIGHTS -> copy(highlights = value)
        ScanControl.BLACK_CLIP -> copy(blackClip = value)
        ScanControl.WHITE_CLIP -> copy(whiteClip = value)
        ScanControl.BLACKS -> copy(blacks = value)
        ScanControl.WHITES -> copy(whites = value)
        ScanControl.SHADOW_ROLLOFF -> copy(shadowRolloff = value)
        ScanControl.HIGHLIGHT_ROLLOFF -> copy(highlightRolloff = value)
        ScanControl.WARMTH -> copy(warmth = value)
        ScanControl.TINT -> copy(tint = value)
        ScanControl.SATURATION -> copy(saturation = value)
        ScanControl.SHADOWS_WARMTH -> copy(shadowsWarmth = value)
        ScanControl.SHADOWS_TINT -> copy(shadowsTint = value)
        ScanControl.MIDTONES_WARMTH -> copy(midtonesWarmth = value)
        ScanControl.MIDTONES_TINT -> copy(midtonesTint = value)
        ScanControl.HIGHLIGHTS_WARMTH -> copy(highlightsWarmth = value)
        ScanControl.HIGHLIGHTS_TINT -> copy(highlightsTint = value)
        ScanControl.SHADOW_END -> copy(shadowEnd = value)
        ScanControl.HIGHLIGHT_START -> copy(highlightStart = value)
        ScanControl.FEATHER -> copy(feather = value)
        ScanControl.SHARPEN_AMOUNT -> copy(sharpenAmount = value)
        ScanControl.SHARPEN_RADIUS -> copy(sharpenRadius = value)
        ScanControl.SHARPEN_THRESHOLD -> copy(sharpenThreshold = value)
        ScanControl.GRAIN_SMOOTH -> copy(grainSmooth = value)
        ScanControl.CHROMA_SMOOTH -> copy(chromaSmooth = value)
    }

    fun resetTone(): ScanFinish = reset(ScanControl.toneFields)
    fun resetColor(): ScanFinish = reset(ScanControl.colorFields)
    fun resetDetail(): ScanFinish = reset(ScanControl.detailFields)

    private fun reset(controls: List<ScanControl>) =
        controls.fold(this) { out, c -> out.replacing(c, c.resetValue) }

    fun blended(
        target: ScanFinish, strength: Double, controls: List<ScanControl> = ScanControl.entries,
    ): ScanFinish {
        val t = strength.coerceIn(0.0, 1.0)
        if (t == 0.0) return this
        return controls.fold(this) { out, c -> out.with(c, value(c) + (target.value(c) - value(c)) * t) }
    }

    fun withFadeGlow(fade: Double, glow: Double): ScanFinish {
        val f = fade.coerceIn(-100.0, 100.0)
        val g = glow.coerceIn(-100.0, 100.0)
        var out = this
        if (f != 0.0) {
            out = out.with(ScanControl.BLACKS, blacks + 0.10 * f)
                .with(ScanControl.SHADOW_ROLLOFF, shadowRolloff + 0.60 * f)
            if (f < 0.0) out = out.with(ScanControl.BLACK_CLIP, blackClip - 0.04 * f)
        }
        if (g != 0.0) {
            out = out.with(ScanControl.WHITES, whites - 0.08 * g)
                .with(ScanControl.HIGHLIGHT_ROLLOFF, highlightRolloff + 0.65 * g)
                .with(ScanControl.HIGHLIGHTS, highlights + 0.20 * g)
        }
        return out
    }

    fun toJson(controls: List<ScanControl> = ScanControl.entries): JSONObject = JSONObject().also { obj ->
        controls.forEach { obj.put(it.id, value(it)) }
    }

    companion object {
        val identity = ScanFinish()
        const val schemaV2 = "filmcomputer.photo.2"
        const val scanVersion = 1

        fun fromJson(json: JSONObject, requireAll: Boolean = true): ScanFinish {
            val controls = ScanControl.entries
            val present = controls.filter { json.has(it.id) }
            require(json.length() == present.size && (!requireAll || present.size == controls.size)) {
                "Unexpected or missing Finish controls."
            }
            val result = present.fold(identity) { out, c ->
                val v = (json.opt(c.id) as? Number)?.toDouble()
                require(v != null && v.isFinite() && v >= c.low - 1e-9 && v <= c.high + 1e-9) {
                    "Invalid Finish value for ${c.id}."
                }
                out.replacing(c, v)
            }
            require(result.highlightStart >= result.shadowEnd + 0.05 - 1e-9 &&
                result.whiteClip >= result.blackClip + 5.0 - 1e-9 && result.whites >= result.blacks + 5.0 - 1e-9) {
                "The Finish ranges overlap."
            }
            return result
        }
    }
}

enum class ScanToneProfile(val title: String, private val target: ScanFinish) {
    LINEAR("Linear", ScanFinish()),
    SOFT("Soft", ScanFinish(contrast = -18.0, shadows = 16.0, highlights = -18.0,
        shadowRolloff = 24.0, highlightRolloff = 32.0)),
    LAB_STANDARD("Lab Standard", ScanFinish(contrast = 12.0, shadows = 6.0, highlights = -10.0,
        shadowRolloff = 10.0, highlightRolloff = 22.0)),
    LAB_HARD("Lab Hard", ScanFinish(contrast = 30.0, shadows = -10.0, highlights = 8.0,
        blackClip = 1.5, highlightRolloff = 14.0)),
    CINEMATIC_FLAT("Cinematic Flat", ScanFinish(contrast = -24.0, shadows = 22.0, highlights = -24.0,
        blacks = 3.5, whites = 95.0, shadowRolloff = 38.0, highlightRolloff = 48.0)),
    CINEMATIC_RICH("Cinematic Rich", ScanFinish(midtones = -6.0, contrast = 22.0, shadows = -8.0,
        highlights = -14.0, blacks = 1.5, shadowRolloff = 28.0, highlightRolloff = 42.0));

    fun apply(entry: ScanFinish, strength: Double = 1.0): ScanFinish =
        entry.blended(target, strength, ScanControl.toneFields.filter { it != ScanControl.EXPOSURE })
}

enum class ScanColorZone(val title: String, val warmthControl: ScanControl, val tintControl: ScanControl) {
    SHADOWS("Shadows", ScanControl.SHADOWS_WARMTH, ScanControl.SHADOWS_TINT),
    MIDTONES("Midtones", ScanControl.MIDTONES_WARMTH, ScanControl.MIDTONES_TINT),
    HIGHLIGHTS("Highlights", ScanControl.HIGHLIGHTS_WARMTH, ScanControl.HIGHLIGHTS_TINT)
}

enum class ScanColorTreatment(val title: String, private val target: ScanFinish) {
    ORIGINAL("Original", ScanFinish()),
    CLEAN_NEUTRALS("Clean Neutrals", ScanFinish(saturation = 96.0, shadowsWarmth = 0.04,
        shadowsTint = 0.01, highlightsWarmth = -0.02)),
    WARM_PORTRAIT("Warm Portrait", ScanFinish(warmth = 0.06, tint = 0.02, saturation = 104.0,
        midtonesWarmth = 0.04, shadowsWarmth = -0.03)),
    VIVID_COLOR("Vivid Color", ScanFinish(saturation = 122.0, midtonesWarmth = 0.02, highlightsWarmth = 0.03));

    fun apply(entry: ScanFinish, strength: Double = 1.0): ScanFinish =
        entry.blended(target, strength, ScanControl.colorFields)
}

enum class ScanDetailPreset(val title: String, private val target: ScanFinish) {
    OFF("Off", ScanFinish()),
    GENTLE("Gentle", ScanFinish(sharpenAmount = 28.0, sharpenRadius = 1.0, sharpenThreshold = 0.025,
        grainSmooth = 18.0, chromaSmooth = 24.0)),
    CRISP("Crisp", ScanFinish(sharpenAmount = 58.0, sharpenRadius = 1.2, sharpenThreshold = 0.015,
        grainSmooth = 10.0, chromaSmooth = 20.0));

    fun apply(entry: ScanFinish, strength: Double = 1.0): ScanFinish =
        entry.blended(target, strength, ScanControl.detailFields)
}

object ScanMath {
    fun linkedColorReadouts(warmth: Double, tint: Double): Triple<Double, Double, Double> = Triple(
        0.5 * warmth + 0.35 * tint,
        0.65 * tint,
        -0.5 * warmth + 0.35 * tint,
    )

    fun tonalWeights(y: Double, finish: ScanFinish): Triple<Double, Double, Double> {
        val t = kotlin.math.sqrt(y.coerceIn(0.0, 1.0))
        fun smoothstep(center: Double): Double {
            val x = ((t - (center - finish.feather)) / (2 * finish.feather)).coerceIn(0.0, 1.0)
            return x * x * (3.0 - 2.0 * x)
        }
        val shadows = 1.0 - smoothstep(finish.shadowEnd)
        val highlights = smoothstep(finish.highlightStart)
        val sum = shadows + highlights
        return if (sum > 1) Triple(shadows / sum, 0.0, highlights / sum)
        else Triple(shadows, 1.0 - sum, highlights)
    }

    // The inspection curve uses the same linear-light transfer as ScanKernel.hpp.
    fun evalToneCurve(y: Double, finish: ScanFinish): Double = with(finish) {
        var u = max(0.0, y)
        if (blackClip > 0 || whiteClip != 100.0) {
            val b = blackClip * 0.01
            u = ((u - b) / max(whiteClip * 0.01 - b, 0.05)).coerceIn(0.0, 1.0)
        }
        if (midtones != 0.0) {
            val gamma = 2.0.pow(-midtones * 0.01)
            u = if (u <= 1) u.pow(gamma) else 1 + gamma * (u - 1)
        }
        if (contrast != 0.0) {
            val pivot = 0.18
            val alpha = 2.0.pow(contrast * 0.01)
            u = when {
                u <= pivot -> pivot * (u / pivot).pow(alpha)
                u <= 1 -> 1 - (1 - pivot) * ((1 - u) / (1 - pivot)).pow(alpha)
                else -> 1 + (u - 1) * min(1.0, 1 / alpha)
            }
        }
        if (shadows != 0.0 || highlights != 0.0) {
            val sn = shadows * 0.01
            val hn = highlights * 0.01
            if (u <= 1) {
                var t = kotlin.math.sqrt(max(u, 0.0))
                val ks = (if (sn >= 0) 1.60 else 0.82) * sn
                t = (t + ks * t * (1 - t).pow(4)).coerceIn(0.0, 1.0)
                val kh = (if (hn >= 0) 0.82 else 1.60) * hn
                t = (t + kh * (1 - t) * t.pow(4)).coerceIn(0.0, 1.0)
                u = t * t
            } else if (hn < 0) u = 1 + (u - 1) * (1 + 0.5 * hn)
        }
        val shadowStrength = shadowRolloff * 0.01
        val shadowLimit = 0.35 * shadowStrength
        if (u > 0 && u < shadowLimit) {
            val t = u / shadowLimit
            val m = 1 - 0.65 * shadowStrength
            u = shadowLimit * t * (m + (1 - m) * t * (2 - t))
        }
        val highlightStrength = highlightRolloff * 0.01
        val highlightLimit = 1 - 0.45 * highlightStrength
        if (highlightStrength > 0 && u > highlightLimit) {
            val x = (u - highlightLimit) / max(1 - highlightLimit, 1e-6)
            u = highlightLimit + (1 - highlightLimit) * (x / (1 + highlightStrength * x))
        }
        if (blacks > 0 || whites < 100) blacks * 0.01 + (whites - blacks) * 0.01 * min(u, 1.0) else u
    }
}
