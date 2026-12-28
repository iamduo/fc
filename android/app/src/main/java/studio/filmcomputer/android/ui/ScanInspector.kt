package studio.filmcomputer.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.core.ScanColorTreatment
import studio.filmcomputer.android.core.ScanColorZone
import studio.filmcomputer.android.core.ScanControl
import studio.filmcomputer.android.core.ScanControl.*
import studio.filmcomputer.android.core.ScanDetailPreset
import studio.filmcomputer.android.core.ScanFinish
import studio.filmcomputer.android.core.ScanMath
import studio.filmcomputer.android.core.ScanToneProfile
import java.util.Locale
import kotlin.math.roundToInt

private val toneShape = ScanControl.toneFields.filterNot { it == EXPOSURE }
private val linkedTone = listOf(BLACKS, SHADOW_ROLLOFF, BLACK_CLIP, WHITES, HIGHLIGHT_ROLLOFF, HIGHLIGHTS)

// A strength sweep always starts from the same values, even after switching tabs.
internal data class ScanMix<T>(val base: ScanFinish, val choice: T, val strength: Double, val result: ScanFinish)
internal data class ScanFadeGlow(val base: ScanFinish, val fade: Double, val glow: Double, val result: ScanFinish)

internal class ScanInspectorTools {
    var profile by mutableStateOf<ScanMix<ScanToneProfile>?>(null)
    var treatment by mutableStateOf<ScanMix<ScanColorTreatment>?>(null)
    var fadeGlow by mutableStateOf<ScanFadeGlow?>(null)
    var zone by mutableStateOf(ScanColorZone.SHADOWS)
    var expandedTone by mutableStateOf(false)
    var expandedRange by mutableStateOf(false)
    var scope by mutableStateOf(ScanScopeKind.HISTOGRAM)
    fun reconcile(finish: ScanFinish) {
        if (profile?.result?.matches(finish, toneShape) == false) profile = null
        if (treatment?.result?.matches(finish, ScanControl.colorFields) == false) treatment = null
        if (fadeGlow?.result?.matches(finish, linkedTone) == false) fadeGlow = null
    }
}

private fun ScanFinish.matches(other: ScanFinish, fields: List<ScanControl>) =
    fields.all { value(it) == other.value(it) }

internal fun ScanControl.limitsFor(finish: ScanFinish) = when (this) {
    HIGHLIGHT_START -> maxOf(low, finish.shadowEnd + 0.05)..high
    SHADOW_END -> low..minOf(high, finish.highlightStart - 0.05)
    else -> low..high
}

private fun ScanFinish.takeFrom(other: ScanFinish, fields: List<ScanControl>): ScanFinish {
    // Restore linked boundaries together so one old endpoint cannot clamp the new one.
    val start = if (fields == ScanControl.colorFields) {
        copy(shadowEnd = other.shadowEnd, highlightStart = other.highlightStart)
    } else this
    return fields.fold(start) { result, field -> result.with(field, other.value(field)) }
}

@Composable
fun ScanInspector(state: ScanState, modifier: Modifier = Modifier) {
    val tools = state.inspectorTools.getOrPut(state.outputId) { ScanInspectorTools() }
    LaunchedEffect(tools, state.committed) { tools.reconcile(state.committed) }
    Column(modifier.background(FcColors.Panel)) {
        Row(Modifier.fillMaxWidth()) {
            ScanTab.entries.forEach { tab ->
                val label = tab.name.lowercase().replaceFirstChar { it.uppercase() }
                PanelOption(label, state.tab == tab, Modifier.weight(1f)
                    .semantics { selected = state.tab == tab }.testTag("scan-tab-" + tab.name.lowercase())) {
                    state.tab = tab
                }
            }
        }
        key(state.tab) {
            Column(
                Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            ) {
                when (state.tab) {
                    ScanTab.TONE -> ToneInspector(state, tools)
                    ScanTab.COLOR -> ColorInspector(state, tools)
                    ScanTab.DETAIL -> DetailInspector(state)
                    ScanTab.INSPECT -> Inspection(state, tools)
                }
                if (state.tab != ScanTab.INSPECT) {
                    HairlineDivider(Modifier.padding(top = 12.dp))
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        val group = state.tab.name.lowercase()
                        Action("Reset $group") {
                            state.commit(when (state.tab) {
                                ScanTab.TONE -> {
                                    tools.profile = null
                                    tools.fadeGlow = null
                                    state.committed.resetTone()
                                }
                                ScanTab.COLOR -> {
                                    tools.treatment = null
                                    state.committed.resetColor()
                                }
                                ScanTab.DETAIL -> state.committed.resetDetail()
                                ScanTab.INSPECT -> state.committed
                            })
                        }
                        Action("Reset all") {
                            tools.profile = null
                            tools.treatment = null
                            tools.fadeGlow = null
                            state.reset()
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Action(title: String, onClick: () -> Unit) {
    Box(
        Modifier.heightIn(min = 44.dp).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 6.dp),
        contentAlignment = Alignment.Center,
    ) { Text(title, fontSize = 13.sp, color = FcColors.Marker) }
}

@Composable
private fun Note(text: String) {
    Text(text, fontSize = 12.sp, lineHeight = 17.sp, color = FcColors.Silver, modifier = Modifier.padding(vertical = 6.dp))
}

@Composable
private fun Options(labels: List<String>, active: Int, columns: Int = labels.size, select: (Int) -> Unit) {
    labels.indices.chunked(columns).forEach { indices ->
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            indices.forEach { i ->
                val selected = i == active
                val shape = RoundedCornerShape(7.dp)
                Box(
                    Modifier.weight(1f).heightIn(min = 44.dp).padding(vertical = 3.dp)
                        .clip(shape).background(if (selected) FcColors.Marker.copy(alpha = 0.14f) else FcColors.PanelElevated)
                        .border(1.dp, if (selected) FcColors.Marker else FcColors.Rule, shape)
                        .selectable(selected, role = Role.Button) { select(i) }
                        .padding(horizontal = if (columns > 3) 1.dp else 4.dp, vertical = 6.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(labels[i], color = if (selected) FcColors.Marker else FcColors.Silver,
                        textAlign = TextAlign.Center, fontSize = if (columns > 3) 11.sp else 12.sp, lineHeight = 15.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal)
                }
            }
            repeat(columns - indices.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun Disclosure(title: String, expanded: Boolean, onToggle: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clickable(role = Role.Button, onClick = onToggle),
        verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = 14.sp, color = FcColors.Ink, modifier = Modifier.weight(1f))
        Icon(if (expanded) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown,
            if (expanded) "Collapse" else "Expand", tint = FcColors.Silver)
    }
}

@Composable
private fun ScaleRow(
    label: String, display: String, value: Double, low: Double, high: Double,
    id: String = label.lowercase(), active: Boolean = false,
    select: (() -> Unit)? = null, numeric: (() -> Unit)? = null,
    change: (Double, Boolean) -> Unit,
) {
    var pending by remember(label) { mutableStateOf<Double?>(null) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.weight(0.88f).heightIn(min = 48.dp)
                .then(if (select == null) Modifier else Modifier.clickable(role = Role.Button, onClick = select)),
            contentAlignment = Alignment.CenterStart,
        ) {
            Text(label, fontSize = 12.sp, lineHeight = 15.sp, color = if (active) FcColors.Marker else FcColors.Ink,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal)
        }
        Slider(
            value = (pending ?: value).coerceIn(low, high).toFloat(),
            valueRange = low.toFloat()..high.toFloat(),
            modifier = Modifier.weight(1.42f).testTag("scan-slider-$id").semantics {
                contentDescription = label
                stateDescription = display
            },
            onValueChange = {
                pending = it.toDouble()
                change(it.toDouble(), false)
            },
            onValueChangeFinished = {
                pending?.let { change(it, true) }
                pending = null
            },
        )
        Box(
            Modifier.widthIn(min = 70.dp).heightIn(min = 48.dp)
                .then(if (numeric == null) Modifier else Modifier.testTag("scan-number-$id")
                    .clickable(role = Role.Button, onClickLabel = "Enter $label", onClick = numeric)),
            contentAlignment = Alignment.CenterEnd,
        ) {
            Text(display, fontSize = 12.sp, color = if (active) FcColors.Marker else FcColors.Silver,
                fontFamily = FontFamily.Monospace)
        }
    }
}

@Composable
private fun Controls(state: ScanState, fields: List<ScanControl>) {
    fields.forEach { control ->
        val value = state.finish.value(control)
        val limits = control.limitsFor(state.finish)
        ScaleRow(
            control.title, control.format(value), value, limits.start, limits.endInclusive,
            id = control.id, active = state.active == control,
            select = { state.active = control },
            numeric = {
                state.active = control
                state.numeric = control
            },
        ) { amount, done ->
            state.active = control
            val next = state.committed.with(control, amount)
            if (done) state.commit(next) else state.preview(next)
        }
    }
}

@Composable
private fun <T> Looks(
    state: ScanState, title: String, choices: List<T>, label: (T) -> String,
    fields: List<ScanControl>, current: ScanMix<T>?, set: (ScanMix<T>?) -> Unit,
    resolve: (T, ScanFinish, Double) -> ScanFinish,
) {
    val committed = state.committed
    val blend = current?.takeIf { committed.matches(it.result, fields) }
    fun apply(choice: T, strength: Double, done: Boolean) {
        val base = blend?.base ?: committed
        val result = committed.takeFrom(resolve(choice, base, strength), fields)
        if (done) {
            set(ScanMix(base, choice, strength, result))
            state.commit(result)
        } else state.preview(result)
    }
    Row(Modifier.heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
        SectionCaption(title, Modifier.weight(1f))
        if (blend != null) Action("Restore") {
            state.commit(committed.takeFrom(blend.base, fields))
            set(null)
        }
    }
    Options(choices.map(label), choices.indexOfFirst { it == blend?.choice }, columns = 2) {
        apply(choices[it], blend?.strength?.takeIf { n -> n > 0 } ?: 1.0, true)
    }
    if (blend != null) {
        var percent by remember(blend) { mutableIntStateOf((blend.strength * 100).roundToInt()) }
        ScaleRow("Strength", "$percent%", percent.toDouble(), 0.0, 100.0) { v, done ->
            percent = v.roundToInt()
            apply(blend.choice, percent / 100.0, done)
        }
    }
}

@Composable
private fun ToneInspector(state: ScanState, tools: ScanInspectorTools) {
    Controls(state, ScanControl.tonePrimaryControls)
    HairlineDivider()
    Looks(state, "Tone profile", ScanToneProfile.entries, { it.title }, toneShape, tools.profile,
        { tools.profile = it }) { choice, entry, strength -> choice.apply(entry, strength) }

    val fields = linkedTone
    val committed = state.committed
    val linked = tools.fadeGlow?.takeIf { it.result.matches(committed, fields) }
    val base = linked?.base ?: committed
    var fade by remember(linked) { mutableIntStateOf(linked?.fade?.roundToInt() ?: 0) }
    var glow by remember(linked) { mutableIntStateOf(linked?.glow?.roundToInt() ?: 0) }
    fun adjust(done: Boolean) {
        val result = committed.takeFrom(base.withFadeGlow(fade.toDouble(), glow.toDouble()), fields)
        if (done) {
            tools.fadeGlow = ScanFadeGlow(base, fade.toDouble(), glow.toDouble(), result)
            state.commit(result)
        } else state.preview(result)
    }
    ScaleRow("Fade", "$fade", fade.toDouble(), -100.0, 100.0) { value, done ->
        fade = value.roundToInt()
        adjust(done)
    }
    ScaleRow("Glow", "$glow", glow.toDouble(), -100.0, 100.0) { value, done ->
        glow = value.roundToInt()
        adjust(done)
    }
    HairlineDivider()
    Disclosure("Advanced tone", tools.expandedTone) { tools.expandedTone = !tools.expandedTone }
    if (tools.expandedTone) {
        ScopeChart(ScanScopeKind.CURVE, state)
        ClippingSummary(state)
        SectionCaption("Input clipping")
        Controls(state, ScanControl.toneAdvancedControls.take(2))
        SectionCaption("Output levels and roll-off")
        Controls(state, ScanControl.toneAdvancedControls.drop(2))
    }
}

@Composable
private fun ColorInspector(state: ScanState, tools: ScanInspectorTools) {
    Options(listOf(if (state.sampling) "Cancel sample" else "Sample neutral", "Suggested balance"),
        when {
            state.sampling -> 0
            state.suggesting -> 1
            else -> -1
        }) { i ->
        state.ensureCanvas()
        state.maskZone = -1
        state.clipping = false
        state.actualPixels = false
        state.loupe = false
        state.placingSecond = false
        state.sampling = i == 0 && !state.sampling
        if (i == 1) state.suggestBalance()
    }
    if (state.sampling) Note("Touch a gray area in the photograph to sample its color.")
    Controls(state, ScanControl.colorGlobalControls)
    BalanceReadouts(state.finish, WARMTH, TINT)
    Looks(state, "Color treatment", ScanColorTreatment.entries, { it.title }, ScanControl.colorFields, tools.treatment,
        { tools.treatment = it }) { choice, entry, strength -> choice.apply(entry, strength) }

    HairlineDivider(Modifier.padding(top = 10.dp))
    val zone = tools.zone
    val masked = state.maskZone >= 0
    Row(verticalAlignment = Alignment.CenterVertically) {
        SectionCaption("Color by tone", Modifier.weight(1f))
        Action(if (masked) "Hide mask" else "Show mask") {
            state.ensureCanvas()
            state.sampling = false
            state.clipping = false
            state.actualPixels = false
            state.maskZone = if (masked) -1 else zone.ordinal
        }
    }
    Options(ScanColorZone.entries.map { it.title }, zone.ordinal) { i ->
        val next = ScanColorZone.entries[i]
        tools.zone = next
        state.active = if (state.active == zone.tintControl) next.tintControl else next.warmthControl
        if (masked) state.maskZone = i
    }
    val fields = listOf(zone.warmthControl, zone.tintControl)
    Controls(state, fields)
    BalanceReadouts(state.finish, zone.warmthControl, zone.tintControl)
    if (fields.any { state.committed.value(it) != it.resetValue }) {
        Action("Reset " + zone.title.lowercase()) { state.commit(state.committed.takeFrom(ScanFinish(), fields)) }
    }
    Disclosure("Range boundaries", tools.expandedRange) { tools.expandedRange = !tools.expandedRange }
    if (tools.expandedRange) {
        val finish = state.finish
        Canvas(Modifier.fillMaxWidth().height(66.dp).background(FcColors.Stage).padding(5.dp)) {
            val colors = listOf(FcColors.CurveBlue, FcColors.Silver, FcColors.CurveAmber)
            val lines = List(3) { Path() }
            repeat(97) { step ->
                val t = step / 96.0
                val values = ScanMath.tonalWeights(t * t, finish).toList()
                lines.forEachIndexed { i, line ->
                    val x = size.width * t.toFloat()
                    val y = size.height * (1f - values[i].toFloat())
                    if (step == 0) line.moveTo(x, y) else line.lineTo(x, y)
                }
            }
            lines.forEachIndexed { i, path ->
                drawPath(path, colors[i], style = Stroke(if (i == zone.ordinal) 2.3.dp.toPx() else 1.dp.toPx()))
            }
        }
        Controls(state, ScanControl.colorRangeControls)
    }
}

@Composable
private fun BalanceReadouts(finish: ScanFinish, warmth: ScanControl, tint: ScanControl) {
    val values = ScanMath.linkedColorReadouts(finish.value(warmth), finish.value(tint)).toList()
    Row(Modifier.fillMaxWidth().padding(vertical = 5.dp), horizontalArrangement = Arrangement.SpaceBetween) {
        listOf("R/C", "G/M", "B/Y").forEachIndexed { i, label ->
            Text(label + String.format(Locale.US, " %+.2f", values[i]), color = FcColors.Silver,
                fontFamily = FontFamily.Monospace, fontSize = 11.sp)
        }
    }
}

@Composable
private fun ZoomOptions(state: ScanState) {
    Options(listOf("Fit", "1:1", "Loupe"), when {
        state.loupe -> 2
        state.actualPixels && !state.clipping && !state.bypass -> 1
        state.transform.isZoomed -> -1
        else -> 0
    }) { index ->
        state.ensureCanvas()
        state.transform = StageTransform()
        if (index == 1) state.clipping = false
        state.actualPixels = index == 1
        state.loupe = index == 2 && !state.loupe
    }
}

@Composable
private fun DetailInspector(state: ScanState) {
    ZoomOptions(state)
    Note("Check a sharp edge and smooth grain at 1:1 before exporting.")
    val presets = ScanDetailPreset.entries
    Options(presets.map { it.title }, presets.indexOfFirst { state.finish.matches(it.apply(state.finish), ScanControl.detailControls) }) { i ->
        state.commit(presets[i].apply(state.committed))
    }
    Controls(state, ScanControl.detailControls)
}

internal enum class ScanScopeKind(val title: String, val caption: String) {
    HISTOGRAM("Hist", "Histogram · RGB and luminance"),
    CURVE("Curve", "Tone curve · Input to output"),
    WAVEFORM("Wave", "Luma waveform · Left to right"),
    PARADE("Parade", "RGB parade · Red, green, blue"),
    VECTOR("Vector", "Vectorscope · Neutral at center"),
}

@Composable
private fun Inspection(state: ScanState, tools: ScanInspectorTools) {
    ZoomOptions(state)
    Row(verticalAlignment = Alignment.CenterVertically) {
        SectionCaption("Clipping", Modifier.weight(1f))
        Action(if (state.clipping) "Hide clipping" else "Show clipping") {
            state.ensureCanvas()
            state.actualPixels = false
            state.clipping = !state.clipping
        }
    }
    ClippingSummary(state, channels = true)
    HairlineDivider(Modifier.padding(vertical = 8.dp))
    Options(ScanScopeKind.entries.map { it.title }, tools.scope.ordinal) { tools.scope = ScanScopeKind.entries[it] }
    ScopeChart(tools.scope, state)
    SectionCaption("Surround", Modifier.padding(top = 12.dp))
    val surrounds = listOf(FcColors.Surround, Color(0xFF808080), Color(0xFFDADADA))
    Options(listOf("Dark", "Mid-gray", "Light"), surrounds.indexOf(state.surround)) {
        state.surround = surrounds[it]
    }
}

@Composable
private fun ClippingSummary(state: ScanState, channels: Boolean = false) {
    val values = state.clippingStats
    if (state.previewBitmap == null || values.size < 10) return
    val labels = if (channels) listOf("Input", "Output", "Red", "Green", "Blue") else listOf("Input", "Output")
    Column(Modifier.fillMaxWidth().padding(bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        labels.forEachIndexed { i, label ->
            val lo = values[if (i < 2) i * 2 else i + 2]
            val hi = values[if (i < 2) i * 2 + 1 else i + 5]
            Row(Modifier.fillMaxWidth()) {
                Text(label, color = FcColors.Silver, fontSize = 12.sp, modifier = Modifier.weight(0.8f))
                listOf("Lo" to lo, "Hi" to hi).forEach { (end, v) ->
                    Text(String.format(Locale.US, "%s %.2f%%", end, v), fontSize = 11.sp, textAlign = TextAlign.End,
                        color = if (v > 0.05f) FcColors.Marker else FcColors.Silver,
                        fontFamily = FontFamily.Monospace, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun ScopeChart(kind: ScanScopeKind, state: ScanState) {
    val scopes = state.scopes
    val finish = state.finish
    Note(kind.caption)
    if (scopes == null && kind != ScanScopeKind.CURVE) {
        Note("Waiting for a preview…")
        return
    }
    Canvas(Modifier.fillMaxWidth().height(136.dp).background(FcColors.Stage, RoundedCornerShape(8.dp)).padding(8.dp)) {
        val w = size.width
        val h = size.height
        val rule = FcColors.Rule.copy(alpha = 0.14f)
        if (kind != ScanScopeKind.VECTOR) {
            repeat(5) { step ->
                val t = step / 4f
                drawLine(rule, Offset(0f, h * t), Offset(w, h * t))
                drawLine(rule, Offset(w * t, 0f), Offset(w * t, h))
            }
        }
        if (kind == ScanScopeKind.CURVE) {
            scopes?.let { histogram(it.histInput, FcColors.Silver, false) }
            drawLine(FcColors.RuleStrong, Offset(0f, h), Offset(w, 0f))
            val path = Path()
            repeat(97) { step ->
                val x = step / 96.0
                val y = ScanMath.evalToneCurve(x, finish).coerceIn(0.0, 1.0)
                val position = Offset(w * x.toFloat(), h * (1f - y.toFloat()))
                if (step == 0) path.moveTo(position.x, position.y) else path.lineTo(position.x, position.y)
            }
            drawPath(path, FcColors.Marker, style = Stroke(1.8.dp.toPx()))
            return@Canvas
        }
        val s = scopes ?: return@Canvas
        when (kind) {
            ScanScopeKind.HISTOGRAM -> {
                histogram(s.histR, FcColors.CurveRed)
                histogram(s.histG, FcColors.CurveGreen)
                histogram(s.histB, FcColors.CurveBlue)
                histogram(s.histLuma, FcColors.Ink)
            }
            ScanScopeKind.WAVEFORM -> density(s.waveLuma, 64, 32, 0f, w, FcColors.Ink)
            ScanScopeKind.PARADE -> {
                density(s.waveR, 64, 32, 0f, w / 3, FcColors.CurveRed)
                density(s.waveG, 64, 32, w / 3, w / 3, FcColors.CurveGreen)
                density(s.waveB, 64, 32, 2 * w / 3, w / 3, FcColors.CurveBlue)
            }
            ScanScopeKind.VECTOR -> {
                drawCircle(FcColors.Rule, h / 2, style = Stroke(1.dp.toPx()))
                drawCircle(rule, h / 4, style = Stroke(1.dp.toPx()))
                drawLine(rule, Offset(center.x, 0f), Offset(center.x, h))
                drawLine(rule, Offset(center.x - h / 2, center.y), Offset(center.x + h / 2, center.y))
                density(s.vectorscope, 40, 40, (w - h) / 2, h, FcColors.Marker)
            }
            ScanScopeKind.CURVE -> Unit
        }
    }
    if (kind == ScanScopeKind.VECTOR && scopes != null) {
        ScanColorZone.entries.forEachIndexed { i, zone ->
            Row(Modifier.fillMaxWidth().padding(top = 4.dp)) {
                Text(zone.title, color = FcColors.Silver, fontSize = 12.sp, modifier = Modifier.weight(1f))
                Text(String.format(Locale.US, "Cb %+.3f  Cr %+.3f", scopes.zoneCasts[i * 2], scopes.zoneCasts[i * 2 + 1]),
                    color = FcColors.Silver, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
            }
        }
    }
}

private fun DrawScope.histogram(values: FloatArray, color: Color, outline: Boolean = true) {
    val path = Path()
    values.forEachIndexed { i, value ->
        val x = size.width * i / values.lastIndex
        val y = size.height * (1f - 0.95f * value.coerceIn(0f, 1f))
        if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
    }
    if (outline) drawPath(path, color, style = Stroke(1.dp.toPx()))
    path.lineTo(size.width, size.height)
    path.lineTo(0f, size.height)
    path.close()
    drawPath(path, color.copy(alpha = 0.14f))
}

private fun DrawScope.density(
    values: FloatArray, columns: Int, rows: Int, left: Float, width: Float, color: Color,
) {
    val cw = width / columns
    val ch = size.height / rows
    values.forEachIndexed { i, density ->
        if (density > 0.02f) {
            // The renderer stores row zero at black, while Compose starts at the top.
            val origin = Offset(left + i % columns * cw, size.height - (i / columns + 1) * ch)
            drawRect(color.copy(alpha = density.coerceIn(0f, 1f)), origin, Size(cw + 0.3f, ch + 0.3f))
        }
    }
}
