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
import kotlin.math.abs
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
    val start = if (fields == ScanControl.colorFields) {
        copy(shadowEnd = other.shadowEnd, highlightStart = other.highlightStart)
    } else this
    return fields.fold(start) { result, field -> result.with(field, other.value(field)) }
}

@Composable
fun ScanInspector(state: ScanState, modifier: Modifier = Modifier) {
    val palette = LocalOpticalPalette.current
    val tools = state.inspectorTools.getOrPut(state.outputId) { ScanInspectorTools() }
    LaunchedEffect(tools, state.committed) { tools.reconcile(state.committed) }
    Column(modifier.background(palette.rail)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
            ScanTab.entries.forEach { tab ->
                val label = tab.name.lowercase().replaceFirstChar { it.uppercase() }
                PanelOption(
                    label,
                    state.tab == tab,
                    Modifier
                        .weight(1f)
                        .semantics { selected = state.tab == tab }
                        .testTag("scan-tab-" + tab.name.lowercase()),
                    isTab = true,
                ) {
                    state.tab = tab
                }
            }
        }
        key(state.tab) {
            Column(
                Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 14.dp, vertical = 10.dp),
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
                            state.commit(
                                when (state.tab) {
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
                                },
                            )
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
    val palette = LocalOpticalPalette.current
    Box(
        Modifier
            .heightIn(min = 40.dp)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            title.uppercase(),
            fontSize = 9.5.sp,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 0.8.sp,
            fontWeight = FontWeight.Medium,
            color = palette.signal,
        )
    }
}

@Composable
private fun Note(text: String) {
    val palette = LocalOpticalPalette.current
    Text(text, fontSize = 11.5.sp, lineHeight = 16.sp, color = palette.ink2, modifier = Modifier.padding(vertical = 5.dp))
}

@Composable
private fun Options(labels: List<String>, active: Int, columns: Int = labels.size, select: (Int) -> Unit) {
    val palette = LocalOpticalPalette.current
    labels.indices.chunked(columns).forEach { indices ->
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            indices.forEach { i ->
                val selected = i == active
                val shape = RoundedCornerShape(6.dp)
                Box(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 38.dp)
                        .padding(vertical = 3.dp)
                        .clip(shape)
                        .background(if (selected) palette.invBg else palette.elev)
                        .border(1.dp, if (selected) palette.invBg else palette.line, shape)
                        .selectable(selected, role = Role.Button) { select(i) }
                        .padding(horizontal = if (columns > 3) 2.dp else 5.dp, vertical = 5.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        labels[i],
                        color = if (selected) palette.invInk else palette.ink2,
                        textAlign = TextAlign.Center,
                        fontSize = if (columns > 3) 10.sp else 11.sp,
                        fontFamily = FontFamily.Monospace,
                        lineHeight = 14.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    )
                }
            }
            repeat(columns - indices.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun Disclosure(title: String, expanded: Boolean, onToggle: () -> Unit) {
    val palette = LocalOpticalPalette.current
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 42.dp)
            .clickable(role = Role.Button, onClick = onToggle),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            title.uppercase(),
            fontSize = 9.5.sp,
            fontFamily = FontFamily.Monospace,
            letterSpacing = 1.0.sp,
            fontWeight = FontWeight.Medium,
            color = palette.ink2,
            modifier = Modifier.weight(1f),
        )
        Icon(
            if (expanded) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown,
            if (expanded) "Collapse" else "Expand",
            tint = palette.ink2,
            modifier = Modifier.size(18.dp),
        )
    }
}

/**
 * Optical Instrument v3 41-tick caliper control row for Finish sliders.
 * Uses Rebate Gold needle ONLY when `active == true`; crisp ink on secondary tracks.
 */
@Composable
private fun ScaleRow(
    label: String, display: String, value: Double, low: Double, high: Double,
    defaultVal: Double = 0.0,
    id: String = label.lowercase(), active: Boolean = false,
    select: (() -> Unit)? = null, numeric: (() -> Unit)? = null,
    change: (Double, Boolean) -> Unit,
) {
    val palette = LocalOpticalPalette.current
    var pending by remember(label) { mutableStateOf<Double?>(null) }
    val shown = (pending ?: value).coerceIn(low, high)
    val step = ((high - low) / 100.0).toFloat().coerceAtLeast(0.01f)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Box(
                Modifier
                    .weight(1f)
                    .heightIn(min = 24.dp)
                    .then(if (select == null) Modifier else Modifier.clickable(role = Role.Button, onClick = select)),
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(
                    label.uppercase(),
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.85.sp,
                    color = if (active) palette.ink else palette.ink2,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                )
            }
            Box(
                Modifier
                    .heightIn(min = 24.dp)
                    .then(
                        if (numeric == null) Modifier
                        else Modifier
                            .testTag("scan-number-$id")
                            .clickable(role = Role.Button, onClickLabel = "Enter $label", onClick = numeric),
                    ),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Text(
                    display,
                    fontSize = 10.sp,
                    color = if (active) palette.signal else palette.ink,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                )
            }
        }
        OpticalCaliperSlider(
            value = shown.toFloat(),
            minVal = low.toFloat(),
            maxVal = high.toFloat(),
            defaultVal = defaultVal.coerceIn(low, high).toFloat(),
            focused = active,
            step = step,
            onChange = { v ->
                pending = v.toDouble()
                change(v.toDouble(), false)
            },
            onCommit = { v ->
                change(v.toDouble(), true)
                pending = null
            },
            modifier = Modifier
                .testTag("scan-slider-$id")
                .semantics {
                    contentDescription = label
                    stateDescription = display
                },
        )
    }
}

@Composable
private fun Controls(state: ScanState, fields: List<ScanControl>) {
    fields.forEach { control ->
        val value = state.finish.value(control)
        val limits = control.limitsFor(state.finish)
        ScaleRow(
            control.title, control.format(value), value, limits.start, limits.endInclusive,
            defaultVal = control.resetValue,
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
    Row(Modifier.heightIn(min = 36.dp), verticalAlignment = Alignment.CenterVertically) {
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
        ScaleRow("Strength", "$percent%", percent.toDouble(), 0.0, 100.0, defaultVal = 100.0) { v, done ->
            percent = v.roundToInt()
            apply(blend.choice, percent / 100.0, done)
        }
    }
}

@Composable
private fun ToneInspector(state: ScanState, tools: ScanInspectorTools) {
    val palette = LocalOpticalPalette.current
    // Hero Digital Finish Readout + Live Tone Loupe Reticle
    OpticalSectionHeader("01", "Digital finish", "−3.0 … +3.0 EV")
    Spacer(Modifier.height(6.dp))
    Row(
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val ev = state.finish.exposure
            val sign = if (ev > 0.005) "+" else if (ev < -0.005) "−" else "+"
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.clickable {
                    state.active = EXPOSURE
                    state.numeric = EXPOSURE
                },
            ) {
                Text(
                    text = "$sign${String.format(Locale.US, "%.2f", abs(ev))}",
                    fontSize = 36.sp,
                    fontWeight = FontWeight.Light,
                    letterSpacing = (-1.4).sp,
                    lineHeight = 36.sp,
                    color = palette.ink,
                )
                Text(
                    "EV",
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = palette.ink2,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
            }
            Text(
                text = "${state.active.shortTitle.uppercase()} · ${state.active.format(state.finish.value(state.active))}",
                fontSize = 9.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.7.sp,
                color = palette.ink2,
            )
        }
        OpticalReticle(
            mode = ReticleMode.ToneLoupe(finish = state.finish, scopes = state.scopes),
            size = 94.dp,
        )
    }

    Controls(state, ScanControl.tonePrimaryControls)
    HairlineDivider(Modifier.padding(vertical = 6.dp))
    Looks(
        state, "Tone profile", ScanToneProfile.entries, { it.title }, toneShape, tools.profile,
        { tools.profile = it },
    ) { choice, entry, strength -> choice.apply(entry, strength) }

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
    ScaleRow("Fade", "$fade", fade.toDouble(), -100.0, 100.0, defaultVal = 0.0) { value, done ->
        fade = value.roundToInt()
        adjust(done)
    }
    ScaleRow("Glow", "$glow", glow.toDouble(), -100.0, 100.0, defaultVal = 0.0) { value, done ->
        glow = value.roundToInt()
        adjust(done)
    }
    HairlineDivider(Modifier.padding(top = 6.dp))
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
    val palette = LocalOpticalPalette.current
    // 01 / Interactive 2D Color Head Reticle (Warmth × Tint)
    OpticalSectionHeader("01", "Color head", "WARMTH × TINT")
    Spacer(Modifier.height(6.dp))
    Row(
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable {
                        state.active = WARMTH
                        state.numeric = WARMTH
                    }
                    .padding(end = 4.dp),
            ) {
                Text(
                    text = "W",
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = palette.ink2,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
                Text(
                    text = WARMTH.format(state.finish.warmth),
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Light,
                    letterSpacing = (-0.9).sp,
                    lineHeight = 25.sp,
                    color = if (abs(state.finish.warmth) > 0.005) palette.signal else palette.ink,
                )
            }
            Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable {
                        state.active = TINT
                        state.numeric = TINT
                    }
                    .padding(end = 4.dp),
            ) {
                Text(
                    text = "T",
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = palette.ink2,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
                Text(
                    text = TINT.format(state.finish.tint),
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Light,
                    letterSpacing = (-0.9).sp,
                    lineHeight = 25.sp,
                    color = if (abs(state.finish.tint) > 0.005) palette.signal else palette.ink,
                )
            }
            Text(
                text = "DRAG RETICLE · COOL↔WARM · G↔M",
                fontSize = 8.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.6.sp,
                color = palette.ink3,
            )
        }
        OpticalReticle(
            mode = ReticleMode.ColorHead(
                warmth = state.finish.warmth,
                tint = state.finish.tint,
                maxWarmth = WARMTH.high,
                maxTint = TINT.high,
                onPreview = { w, t ->
                    state.active = WARMTH
                    state.preview(state.committed.with(WARMTH, w).with(TINT, t))
                },
                onCommit = { w, t ->
                    state.active = WARMTH
                    state.commit(state.committed.with(WARMTH, w).with(TINT, t))
                },
            ),
            size = 96.dp,
        )
    }

    OpticalSectionHeader("02", "Neutral sampling", if (state.sampling) "TAP PHOTO" else "AUTO / SPOT", trailingAccent = state.sampling)
    Spacer(Modifier.height(4.dp))
    Options(
        listOf(if (state.sampling) "Cancel sample" else "Sample neutral", "Suggested balance"),
        when {
            state.sampling -> 0
            state.suggesting -> 1
            else -> -1
        },
    ) { i ->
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
    Looks(
        state, "Color treatment", ScanColorTreatment.entries, { it.title }, ScanControl.colorFields, tools.treatment,
        { tools.treatment = it },
    ) { choice, entry, strength -> choice.apply(entry, strength) }

    HairlineDivider(Modifier.padding(top = 10.dp))
    val zone = tools.zone
    val masked = state.maskZone >= 0
    Spacer(Modifier.height(6.dp))
    OpticalSectionHeader(
        index = "03",
        title = "Color by tone",
        trailing = if (masked) "HIDE MASK" else "SHOW MASK",
        trailingAccent = masked,
        onTrailingClick = {
            state.ensureCanvas()
            state.sampling = false
            state.clipping = false
            state.actualPixels = false
            state.maskZone = if (masked) -1 else zone.ordinal
        },
    )
    Spacer(Modifier.height(4.dp))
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
        Canvas(
            Modifier
                .fillMaxWidth()
                .height(66.dp)
                .clip(RoundedCornerShape(7.dp))
                .background(palette.well)
                .border(1.dp, palette.line, RoundedCornerShape(7.dp))
                .padding(6.dp),
        ) {
            val colors = listOf(DarkroomPalette.curveBlue, Color(0xFFF3F2EE), DarkroomPalette.curveAmber)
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
                drawPath(path, colors[i], style = Stroke(if (i == zone.ordinal) 2.2.dp.toPx() else 1.dp.toPx()))
            }
        }
        Controls(state, ScanControl.colorRangeControls)
    }
}

@Composable
private fun BalanceReadouts(finish: ScanFinish, warmth: ScanControl, tint: ScanControl) {
    val values = ScanMath.linkedColorReadouts(finish.value(warmth), finish.value(tint)).toList()
    OpticalLedger(
        entries = listOf("R/C", "G/M", "B/Y").mapIndexed { i, label ->
            OpticalLedgerEntry(label, String.format(Locale.US, "%+.2f", values[i]))
        },
        modifier = Modifier.padding(vertical = 4.dp),
    )
}

@Composable
private fun ZoomOptions(state: ScanState) {
    Options(
        listOf("Fit", "1:1", "Loupe"),
        when {
            state.loupe -> 2
            state.actualPixels && !state.clipping && !state.bypass -> 1
            state.transform.isZoomed -> -1
            else -> 0
        },
    ) { index ->
        state.ensureCanvas()
        state.transform = StageTransform()
        if (index == 1) state.clipping = false
        state.actualPixels = index == 1
        state.loupe = index == 2 && !state.loupe
    }
}

@Composable
private fun DetailInspector(state: ScanState) {
    OpticalSectionHeader("01", "Magnification & presets", "1:1 CHECK")
    Spacer(Modifier.height(4.dp))
    ZoomOptions(state)
    Note("Check a sharp edge and smooth grain at 1:1 before exporting.")
    val presets = ScanDetailPreset.entries
    Options(presets.map { it.title }, presets.indexOfFirst { state.finish.matches(it.apply(state.finish), ScanControl.detailControls) }) { i ->
        state.commit(presets[i].apply(state.committed))
    }
    HairlineDivider(Modifier.padding(vertical = 6.dp))
    OpticalSectionHeader("02", "Edge & grain", "MICROMETERS")
    Spacer(Modifier.height(4.dp))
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
    OpticalSectionHeader("01", "Inspection & clipping", if (state.clipping) "OVERLAY ON" else "CLEAN", trailingAccent = state.clipping)
    Spacer(Modifier.height(4.dp))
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
    OpticalSectionHeader("02", "Optical scopes", tools.scope.title)
    Spacer(Modifier.height(4.dp))
    Options(ScanScopeKind.entries.map { it.title }, tools.scope.ordinal) { tools.scope = ScanScopeKind.entries[it] }
    ScopeChart(tools.scope, state)
    HairlineDivider(Modifier.padding(vertical = 8.dp))
    OpticalSectionHeader("03", "Viewing surround", "CALIBRATED")
    Spacer(Modifier.height(4.dp))
    val surrounds = listOf(DarkroomPalette.well, Color(0xFF808080), Color(0xFFDADADA))
    Options(listOf("Dark", "Mid-gray", "Light"), surrounds.indexOf(state.surround).coerceAtLeast(0)) {
        state.surround = surrounds[it]
    }
}

@Composable
private fun ClippingSummary(state: ScanState, channels: Boolean = false) {
    val palette = LocalOpticalPalette.current
    val values = state.clippingStats
    if (state.previewBitmap == null || values.size < 10) return
    val labels = if (channels) listOf("Input", "Output", "Red", "Green", "Blue") else listOf("Input", "Output")
    val shape = RoundedCornerShape(7.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 6.dp)
            .clip(shape)
            .background(palette.surface)
            .border(1.dp, palette.line, shape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        labels.forEachIndexed { i, label ->
            val lo = values[if (i < 2) i * 2 else i + 2]
            val hi = values[if (i < 2) i * 2 + 1 else i + 5]
            Row(Modifier.fillMaxWidth()) {
                Text(label.uppercase(), color = palette.ink2, fontFamily = FontFamily.Monospace, fontSize = 9.5.sp, modifier = Modifier.weight(0.8f))
                listOf("Lo" to lo, "Hi" to hi).forEach { (end, v) ->
                    Text(
                        String.format(Locale.US, "%s %.2f%%", end, v),
                        fontSize = 10.sp,
                        textAlign = TextAlign.End,
                        color = if (v > 0.05f) palette.signal else palette.ink,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

@Composable
private fun ScopeChart(kind: ScanScopeKind, state: ScanState) {
    val palette = LocalOpticalPalette.current
    val scopes = state.scopes
    val finish = state.finish
    Note(kind.caption)
    if (scopes == null && kind != ScanScopeKind.CURVE) {
        Note("Waiting for a preview…")
        return
    }
    val shape = RoundedCornerShape(8.dp)
    Canvas(
        Modifier
            .fillMaxWidth()
            .height(136.dp)
            .clip(shape)
            .background(palette.well)
            .border(1.dp, if (palette.isLight) palette.lineStrong else palette.line, shape)
            .padding(8.dp),
    ) {
        val w = size.width
        val h = size.height
        val rule = Color.White.copy(alpha = 0.10f)
        if (kind != ScanScopeKind.VECTOR) {
            repeat(5) { step ->
                val t = step / 4f
                drawLine(rule, Offset(0f, h * t), Offset(w, h * t))
                drawLine(rule, Offset(w * t, 0f), Offset(w * t, h))
            }
        }
        if (kind == ScanScopeKind.CURVE) {
            scopes?.let { histogram(it.histInput, Color(0xFF8C8C92), false) }
            drawLine(Color.White.copy(alpha = 0.25f), Offset(0f, h), Offset(w, 0f))
            val path = Path()
            repeat(97) { step ->
                val x = step / 96.0
                val y = ScanMath.evalToneCurve(x, finish).coerceIn(0.0, 1.0)
                val position = Offset(w * x.toFloat(), h * (1f - y.toFloat()))
                if (step == 0) path.moveTo(position.x, position.y) else path.lineTo(position.x, position.y)
            }
            drawPath(path, palette.wellSignal, style = Stroke(1.8.dp.toPx()))
            return@Canvas
        }
        val s = scopes ?: return@Canvas
        when (kind) {
            ScanScopeKind.HISTOGRAM -> {
                histogram(s.histR, DarkroomPalette.curveRed)
                histogram(s.histG, DarkroomPalette.curveGreen)
                histogram(s.histB, DarkroomPalette.curveBlue)
                histogram(s.histLuma, Color(0xFFF3F2EE))
            }
            ScanScopeKind.WAVEFORM -> density(s.waveLuma, 64, 32, 0f, w, Color(0xFFF3F2EE))
            ScanScopeKind.PARADE -> {
                density(s.waveR, 64, 32, 0f, w / 3, DarkroomPalette.curveRed)
                density(s.waveG, 64, 32, w / 3, w / 3, DarkroomPalette.curveGreen)
                density(s.waveB, 64, 32, 2 * w / 3, w / 3, DarkroomPalette.curveBlue)
            }
            ScanScopeKind.VECTOR -> {
                drawCircle(Color.White.copy(alpha = 0.22f), h / 2, style = Stroke(1.dp.toPx()))
                drawCircle(rule, h / 4, style = Stroke(1.dp.toPx()))
                drawLine(rule, Offset(center.x, 0f), Offset(center.x, h))
                drawLine(rule, Offset(center.x - h / 2, center.y), Offset(center.x + h / 2, center.y))
                density(s.vectorscope, 40, 40, (w - h) / 2, h, palette.wellSignal)
            }
            ScanScopeKind.CURVE -> Unit
        }
    }
    if (kind == ScanScopeKind.VECTOR && scopes != null) {
        ScanColorZone.entries.forEachIndexed { i, zone ->
            Row(Modifier.fillMaxWidth().padding(top = 4.dp)) {
                Text(zone.title, color = palette.ink2, fontSize = 11.5.sp, modifier = Modifier.weight(1f))
                Text(
                    String.format(Locale.US, "Cb %+.3f  Cr %+.3f", scopes.zoneCasts[i * 2], scopes.zoneCasts[i * 2 + 1]),
                    color = palette.ink,
                    fontSize = 10.5.sp,
                    fontFamily = FontFamily.Monospace,
                )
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
    drawPath(path, color.copy(alpha = 0.16f))
}

private fun DrawScope.density(
    values: FloatArray, columns: Int, rows: Int, left: Float, width: Float, color: Color,
) {
    val cw = width / columns
    val ch = size.height / rows
    values.forEachIndexed { i, density ->
        if (density > 0.02f) {
            val origin = Offset(left + i % columns * cw, size.height - (i / columns + 1) * ch)
            drawRect(color.copy(alpha = density.coerceIn(0f, 1f)), origin, Size(cw + 0.3f, ch + 0.3f))
        }
    }
}
