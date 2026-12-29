package studio.filmcomputer.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import studio.filmcomputer.android.core.DarkroomEngine
import studio.filmcomputer.android.core.Frame
import studio.filmcomputer.android.core.ScanControl
import studio.filmcomputer.android.core.ScanFinish

@Composable
private fun ScanDialog(
    maxWidth: Int, dismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val shape = RoundedCornerShape(12.dp)
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            Modifier
                .padding(12.dp)
                .widthIn(max = maxWidth.dp)
                .fillMaxWidth()
                .border(1.dp, palette.lineStrong, shape),
            shape = shape,
            color = palette.rail,
            contentColor = palette.ink,
        ) {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                content = content,
            )
        }
    }
}

@Composable
internal fun ScanNumber(control: ScanControl, state: ScanState) {
    val palette = LocalOpticalPalette.current
    val original = remember(state, control) { state.committed }
    val limits = control.limitsFor(original)
    val low = limits.start
    val high = limits.endInclusive
    fun entry(value: Double): TextFieldValue {
        val text = control.format(value, compact = true).removePrefix("+")
        return TextFieldValue(text, selection = TextRange(0, text.length))
    }
    var input by remember(state, control) { mutableStateOf(entry(original.value(control))) }
    val number = input.text.trim().replace(',', '.').replace('−', '-').toDoubleOrNull()
        ?.takeIf { it.isFinite() && it >= low - 1e-9 && it <= high + 1e-9 }
    val next = number?.let { original.with(control, it) }
    val value = next?.value(control) ?: original.value(control)
    fun dismiss() {
        state.cancelPreview()
        state.numeric = null
    }
    fun apply() {
        if (next != null) {
            state.commit(next)
            state.numeric = null
        }
    }
    DisposableEffect(state, control, next) {
        if (next != null && next != original) state.preview(next) else state.cancelPreview()
        onDispose { state.cancelPreview() }
    }

    ScanDialog(410, ::dismiss) {
        OpticalSectionHeader("01", "Precise finish value", "${control.format(low)} … ${control.format(high)}")
        PanelHeading(control.title)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            IconButton(
                onClick = { input = entry(control.clamp(value - control.fineStep)) },
                enabled = value > low + 1e-9,
                modifier = Modifier
                    .size(38.dp)
                    .clip(RoundedCornerShape(7.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(7.dp)),
            ) {
                Icon(Icons.Default.Remove, contentDescription = "Decrease " + control.title, tint = palette.ink, modifier = Modifier.size(16.dp))
            }
            OutlinedTextField(
                input,
                onValueChange = { input = it },
                modifier = Modifier.weight(1f).testTag("scan-numeric-value"),
                label = { Text("Value") },
                suffix = { if (control.unit.isNotEmpty()) Text(control.unit, fontFamily = FontFamily.Monospace) },
                singleLine = true,
                isError = next == null,
                colors = opticalTextFieldColors(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { apply() }),
            )
            IconButton(
                onClick = { input = entry(control.clamp(value + control.fineStep)) },
                enabled = value < high - 1e-9,
                modifier = Modifier
                    .size(38.dp)
                    .clip(RoundedCornerShape(7.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(7.dp)),
            ) {
                Icon(Icons.Default.Add, contentDescription = "Increase " + control.title, tint = palette.ink, modifier = Modifier.size(16.dp))
            }
        }
        val range = control.format(low) + " to " + control.format(high)
        Text(
            if (next == null) "Enter a value from $range" else "$range  ·  " + control.format(value),
            color = if (next == null) palette.danger else palette.ink2,
            fontSize = 11.5.sp,
            fontFamily = FontFamily.Monospace,
        )
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            if (low < 0) {
                TextButton(
                    onClick = {
                        val text = input.text.removePrefix("+")
                        val signed = if (text.startsWith("-")) text.drop(1) else "-$text"
                        input = TextFieldValue(signed, TextRange(if (signed.startsWith("-")) 1 else 0, signed.length))
                    },
                    contentPadding = PaddingValues(4.dp),
                    modifier = Modifier.widthIn(min = 40.dp).semantics { contentDescription = "Change sign" },
                ) {
                    Text("±", fontSize = 19.sp, color = palette.ink)
                }
            }
            TextButton(onClick = { input = entry(control.resetValue) }, contentPadding = PaddingValues(4.dp)) {
                Text("Reset", color = palette.signal, fontFamily = FontFamily.Monospace, fontSize = 11.sp)
            }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = ::dismiss) { Text("Cancel", color = palette.ink2) }
            Button(
                onClick = ::apply,
                enabled = next != null,
                colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                shape = RoundedCornerShape(7.dp),
                contentPadding = PaddingValues(horizontal = 16.dp),
                modifier = Modifier.testTag("scan-numeric-apply"),
            ) { Text("Apply", fontWeight = FontWeight.SemiBold) }
        }
    }
}

@Composable
internal fun BalancePicker(engine: DarkroomEngine, frame: Frame, state: ScanState) {
    val palette = LocalOpticalPalette.current
    val choices = state.balance
    val base = state.draft
    val decision = base.frozen ?: state.decision
    fun close() {
        state.cancelPreview()
        state.balance = emptyList()
        state.panel = null
    }
    ScanDialog(720, ::close) {
        OpticalSectionHeader("01", "Spectral balance", "SELECT CANDIDATE")
        PanelHeading("Color balance", "NEUTRAL SAMPLE & SUGGESTIONS") {
            TextButton(onClick = ::close) { Text("Cancel", color = palette.ink2) }
        }
        Text("Tap a preview to keep that balance in your draft.", color = palette.ink2, fontSize = 12.5.sp)
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val columns = if (choices.size == 4 && maxWidth < 480.dp) 2 else choices.size.coerceAtLeast(1)
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                choices.chunked(columns).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        row.forEach { choice ->
                            val edit = state.live(choice.finish, base)
                            val preview by produceState<Pair<Boolean, android.graphics.Bitmap?>>(false to null, frame, edit, decision) {
                                val image = state.render { engine.renderScanPreview(frame, edit, decision, 480) }
                                value = true to image?.bitmap
                            }
                            val bitmap = preview.second
                            val shape = RoundedCornerShape(8.dp)
                            val active = choice.finish == state.committed
                            Column(
                                Modifier
                                    .weight(1f)
                                    .clip(shape)
                                    .background(if (active) palette.elev else palette.surface)
                                    .border(if (active) 1.5.dp else 1.dp, if (active) palette.signal else palette.line, shape)
                                    .clickable(enabled = bitmap != null, role = Role.Button) {
                                        state.commit(choice.finish)
                                        close()
                                    }
                                    .padding(6.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Box(
                                    Modifier
                                        .fillMaxWidth()
                                        .aspectRatio(1f)
                                        .clip(RoundedCornerShape(4.dp))
                                        .background(palette.well),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    when {
                                        bitmap != null -> Image(
                                            bitmap.asImageBitmap(),
                                            contentDescription = null,
                                            contentScale = ContentScale.Fit,
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                        !preview.first -> CircularProgressIndicator(color = palette.wellSignal, modifier = Modifier.size(20.dp), strokeWidth = 1.8.dp)
                                        else -> Text("Unavailable", fontSize = 10.sp, color = Color(0x99F3F2EE))
                                    }
                                }
                                Text(
                                    choice.title,
                                    fontSize = 12.5.sp,
                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                    color = if (active) palette.signal else palette.ink,
                                    modifier = Modifier.padding(vertical = 5.dp),
                                )
                                BalanceNumbers(choice.finish)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BalanceNumbers(finish: ScanFinish) {
    val palette = LocalOpticalPalette.current
    Text("W " + ScanControl.WARMTH.format(finish.warmth), fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
    Text("T " + ScanControl.TINT.format(finish.tint), fontSize = 10.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
}
