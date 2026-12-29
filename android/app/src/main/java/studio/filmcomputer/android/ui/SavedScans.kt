package studio.filmcomputer.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.core.*
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import kotlin.math.roundToInt

internal data class SavedScan(
    val id: String,
    val name: String,
    val proof: Edit? = null,
    val preset: ScanFinish? = null,
)

internal class SavedScanArchive(
    private val store: LibraryStore,
    private val catalog: Catalog,
    frame: Frame,
    private val stock: Stock,
    private val entry: Edit,
    private val proofs: Boolean,
) {
    private val stockKey = entry.scanStockKey(stock)
    private val scope = if (proofs) sha256Hex(frame.id + "\u0000" + stockKey) else "presets"
    private val folder = File(store.rootDir, if (proofs) "Scans/Proofs/$scope" else "Scans/Presets")

    private fun file(id: String) = File(folder, "${UUID.fromString(id)}.json")

    private fun readProof(record: JSONObject): Edit {
        require(record.getString("stock") == stock.id && catalog.stocks.getOrNull(entry.index)?.id == stock.id)
        val json = record.getJSONObject("edit")
        val edit = store.decodeEdit(json).copy(index = entry.index)
        require(edit.supportsScan(stock) && edit.scanStockKey(stock) == stockKey)
        require(edit.virtual?.validFor(stock, catalog) != false)
        require(edit.crop == null || Framing.valid(edit.crop))
        require(edit.subject == null || Framing.valid(edit.subject))
        require(!stock.paper || edit.paper == null || catalog.paperModels.containsKey(edit.paper))
        require((json.optJSONObject("scans")?.length() ?: 0) == edit.scans.size)
        require(record.getString("revision") == edit.revision(stock, catalog))
        require(record.getString("model") == edit.model(stock, catalog))
        require(record.getString("implementation") == catalog.scanImplementation)
        return edit
    }

    fun load(): List<SavedScan> {
        if (!folder.exists()) return emptyList()
        val files = checkNotNull(folder.listFiles { f -> f.extension == "json" })
        return files.sortedByDescending { it.lastModified() }.map { f ->
            val id = f.nameWithoutExtension
            val json = runCatching { JSONObject(f.readText()) }.getOrNull()
            val name = json?.optString("name")?.takeIf { it.isNotBlank() } ?: "Unreadable item"
            runCatching {
                require(json != null && json.getInt("version") == 1 && json.getString("scope") == scope)
                if (proofs) SavedScan(id, name, proof = readProof(json))
                else SavedScan(id, name, preset = ScanFinish.fromJson(json.getJSONObject("finish")))
            }.getOrElse { SavedScan(id, name) }
        }
    }

    private fun write(id: String, json: JSONObject) {
        check(folder.isDirectory || folder.mkdirs())
        val temp = File.createTempFile("scan-", ".tmp", folder)
        try {
            temp.outputStream().use { out ->
                out.write(json.toString().toByteArray(Charsets.UTF_8))
                out.fd.sync()
            }
            Files.move(temp.toPath(), file(id).toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally {
            temp.delete()
        }
    }

    fun save(name: String, edit: Edit) {
        require(edit.scanStockKey(stock) == stockKey && edit.supportsScan(stock))
        val json = JSONObject().put("version", 1).put("scope", scope).put("name", name)
        if (proofs) {
            json.put("stock", stock.id)
                .put("revision", edit.revision(stock, catalog))
                .put("model", edit.model(stock, catalog))
                .put("implementation", catalog.scanImplementation)
                .put("edit", store.encodeEdit(edit))
        } else {
            json.put("finish", edit.activeScan(stock).toJson())
        }
        write(UUID.randomUUID().toString(), json)
    }

    fun rename(item: SavedScan, name: String) {
        val json = JSONObject(file(item.id).readText())
        require(json.getString("scope") == scope && json.getInt("version") == 1)
        write(item.id, json.put("name", name))
    }

    fun delete(item: SavedScan) = check(file(item.id).delete())

    fun restored(proof: Edit, current: Edit): Edit {
        require(proof.scanStockKey(stock) == stockKey && proof.index == current.index)
        val prefix = "$stockKey::"
        return proof.copy(
            scans = current.scans.filterKeys { !it.startsWith(prefix) } +
                proof.scans.filterKeys { it.startsWith(prefix) },
        )
    }
}

private enum class SavedAction { LIST, SAVE, RENAME, DELETE, MIX }

@Composable
internal fun SavedScans(vm: AppViewModel, frame: Frame, state: ScanState) {
    val palette = LocalOpticalPalette.current
    val proofs = state.panel == ScanPanel.PROOFS
    val archive = remember(state, proofs) {
        SavedScanArchive(vm.store, vm.engine.catalog, frame, state.stock, state.entry, proofs)
    }
    val scope = rememberCoroutineScope()
    var rows by remember(archive) { mutableStateOf(emptyList<SavedScan>()) }
    var action by remember(archive) { mutableStateOf(SavedAction.LIST) }
    var selected by remember(archive) { mutableStateOf<SavedScan?>(null) }
    var name by remember(archive) { mutableStateOf("") }
    var busy by remember(archive) { mutableStateOf(true) }
    var error by remember(archive) { mutableStateOf<String?>(null) }
    val noun = if (proofs) "proof" else "preset"
    val item = selected

    suspend fun refresh(write: () -> Unit = {}) {
        try {
            rows = withContext(Dispatchers.IO) { write(); archive.load() }
            error = null
            action = SavedAction.LIST
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (_: Exception) {
            error = "Couldn’t access saved ${noun}s. Check available storage and try again."
        } finally {
            busy = false
        }
    }

    LaunchedEffect(archive) { refresh() }
    fun back() {
        if (busy) return
        if (action == SavedAction.LIST) state.panel = null
        else {
            error = null
            action = SavedAction.LIST
        }
    }
    fun update() {
        val title = name.trim()
        if (busy) return
        val operation = action
        val snapshot = state.result().let { edit ->
            if (edit.assisted && edit.frozen == null) edit.copy(frozen = state.decision) else edit
        }
        busy = true
        scope.launch {
            refresh {
                when (operation) {
                    SavedAction.SAVE -> archive.save(title, snapshot)
                    SavedAction.RENAME -> archive.rename(checkNotNull(item), title)
                    SavedAction.DELETE -> archive.delete(checkNotNull(item))
                    else -> error("Unexpected operation")
                }
            }
            if (error == null && proofs && item?.proof != null && item.name == state.pinName) {
                if (operation == SavedAction.RENAME) state.pinName = title
                if (operation == SavedAction.DELETE) state.unpinProof()
            }
        }
    }

    val dialogShape = RoundedCornerShape(12.dp)
    Dialog(onDismissRequest = ::back, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            Modifier
                .padding(12.dp)
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .imePadding()
                .border(1.dp, palette.lineStrong, dialogShape),
            shape = dialogShape,
            color = palette.rail,
            contentColor = palette.ink,
        ) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OpticalSectionHeader(
                    index = "01",
                    title = if (proofs) "Proof ledger" else "Preset vault",
                    trailing = "${rows.size} SAVED",
                )
                PanelHeading(
                    when (action) {
                        SavedAction.LIST -> if (proofs) "Proofs" else "Finish presets"
                        SavedAction.SAVE -> "Save $noun"
                        SavedAction.RENAME -> "Rename $noun"
                        SavedAction.DELETE -> "Delete $noun?"
                        SavedAction.MIX -> item?.name.orEmpty()
                    },
                ) {
                    TextButton(onClick = ::back, enabled = !busy) {
                        Text(if (action == SavedAction.LIST) "Done" else "Cancel", color = palette.ink2)
                    }
                }
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth(), color = palette.signal)
                error?.let { Text(it, color = palette.danger, fontSize = 12.5.sp) }
                if (action == SavedAction.LIST) {
                    LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth()) {
                        item {
                            Text(
                                if (proofs) "THIS FRAME · ${state.entry.stockName(vm.engine.catalog).uppercase()}"
                                else "USE A SAVED FINISH ON ANY STOCK OR OUTPUT",
                                fontSize = 9.5.sp,
                                fontFamily = FontFamily.Monospace,
                                letterSpacing = 0.8.sp,
                                color = palette.ink2,
                                modifier = Modifier.padding(bottom = 8.dp),
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.padding(bottom = 10.dp),
                            ) {
                                Button(
                                    onClick = {
                                        name = ""
                                        selected = null
                                        action = SavedAction.SAVE
                                    },
                                    enabled = !busy && (!proofs || !state.draft.assisted || state.decision != null),
                                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                                    shape = RoundedCornerShape(7.dp),
                                    modifier = Modifier.testTag("scan-save-$noun"),
                                ) { Text("Save $noun", fontWeight = FontWeight.SemiBold) }
                                if (proofs && state.pinned != null) {
                                    TextButton(onClick = { state.unpinProof() }) { Text("UNPIN", fontFamily = FontFamily.Monospace, fontSize = 10.sp, color = palette.signal) }
                                }
                            }
                            if (rows.isEmpty() && !busy && error == null) {
                                Text(
                                    "No saved ${noun}s yet.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = palette.ink2,
                                    modifier = Modifier.padding(vertical = 10.dp),
                                )
                            }
                        }
                        items(rows, key = { it.id }) { row ->
                            val proof = row.proof
                            val usable = proof != null || row.preset != null
                            val isPinned = proofs && state.pinned != null && row.name == state.pinName
                            val cardShape = RoundedCornerShape(8.dp)
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 4.dp)
                                    .clip(cardShape)
                                    .background(if (isPinned) palette.elev else palette.surface)
                                    .border(if (isPinned) 1.3.dp else 1.dp, if (isPinned) palette.signal else palette.line, cardShape)
                                    .padding(horizontal = 12.dp, vertical = 9.dp),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(row.name, maxLines = 2, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium, color = palette.ink)
                                            if (isPinned) {
                                                Text("● PINNED", fontSize = 8.5.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
                                            }
                                        }
                                        val label = when {
                                            !usable -> "Unavailable in this version"
                                            proof != null -> PrintPaper.fromCode(proof.scanOutputId(state.stock))?.label ?: "Lab Scan"
                                            else -> null
                                        }
                                        label?.let {
                                            Text(it.uppercase(), fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                                        }
                                    }
                                    IconButton(
                                        onClick = {
                                            selected = row
                                            name = row.name
                                            action = SavedAction.RENAME
                                        },
                                        enabled = usable,
                                        modifier = Modifier.size(34.dp),
                                    ) { Icon(Icons.Default.Edit, "Rename " + row.name, tint = palette.ink2, modifier = Modifier.size(16.dp)) }
                                    IconButton(
                                        onClick = {
                                            selected = row
                                            action = SavedAction.DELETE
                                        },
                                        modifier = Modifier.size(34.dp),
                                    ) { Icon(Icons.Default.Delete, "Delete " + row.name, tint = palette.ink3, modifier = Modifier.size(16.dp)) }
                                }
                                if (proof != null) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 4.dp)) {
                                        OpticalPill(
                                            text = "Pin & Compare",
                                            active = isPinned,
                                            onClick = {
                                                state.pinned = proof
                                                state.pinName = row.name
                                                state.select(ScanMode.PINNED)
                                                state.panel = null
                                            },
                                        )
                                        OpticalPill(
                                            text = "Restore",
                                            active = false,
                                            onClick = {
                                                state.change(archive.restored(proof, state.draft))
                                                state.select(ScanMode.ADJUSTED)
                                                state.panel = null
                                            },
                                        )
                                    }
                                } else if (row.preset != null) {
                                    OpticalPill(
                                        text = "Use preset",
                                        active = false,
                                        onClick = {
                                            selected = row
                                            action = SavedAction.MIX
                                        },
                                        modifier = Modifier.padding(top = 4.dp),
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Column(
                        Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        when (action) {
                            SavedAction.SAVE, SavedAction.RENAME -> {
                                val duplicate = rows.any { it.id != item?.id && it.name.equals(name.trim(), ignoreCase = true) }
                                val ready = name.isNotBlank() && !duplicate && !busy
                                OutlinedTextField(
                                    name,
                                    onValueChange = { name = it.take(64) },
                                    singleLine = true,
                                    label = { Text("Name") },
                                    enabled = !busy,
                                    isError = duplicate,
                                    colors = opticalTextFieldColors(),
                                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                    keyboardActions = KeyboardActions(onDone = { if (ready) update() }),
                                    modifier = Modifier.fillMaxWidth().testTag("scan-saved-name"),
                                )
                                if (duplicate) Text("This name is already in use.", color = palette.danger, fontSize = 12.sp)
                                Button(
                                    onClick = ::update,
                                    enabled = ready,
                                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                                    shape = RoundedCornerShape(7.dp),
                                ) {
                                    Text(if (action == SavedAction.SAVE) "Save" else "Rename", fontWeight = FontWeight.SemiBold)
                                }
                            }
                            SavedAction.DELETE -> {
                                Text("Remove “${item?.name}” from saved ${noun}s? Your working edit will stay as it is.", color = palette.ink2)
                                TextButton(onClick = ::update, enabled = !busy) { Text("Delete $noun", color = palette.danger) }
                            }
                            SavedAction.MIX -> item?.preset?.let { PresetStrength(it, state) }
                            else -> Unit
                        }
                    }
                }
            }
        }
    }
}

internal fun ScanState.unpinProof() {
    pinned = null
    pinName = ""
    if (mode == ScanMode.PINNED) select(ScanMode.ADJUSTED)
}

@Composable
private fun PresetStrength(target: ScanFinish, state: ScanState) {
    val palette = LocalOpticalPalette.current
    val entry = remember(state) { state.committed }
    var amount by remember(target) { mutableFloatStateOf(100f) }
    val result = if (amount == 100f) target else entry.blended(target, amount / 100.0)
    DisposableEffect(state, result) {
        state.preview(result)
        onDispose { state.cancelPreview() }
    }
    state.previewBitmap?.let {
        Image(
            it.asImageBitmap(),
            "Preset preview",
            Modifier
                .fillMaxWidth()
                .height(152.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(palette.well),
        )
    }
    OpticalSectionHeader("01", "Preset strength", "${amount.roundToInt()}%")
    OpticalCaliperSlider(
        value = amount,
        minVal = 0f,
        maxVal = 100f,
        defaultVal = 100f,
        focused = true,
        step = 1f,
        onChange = { amount = it.roundToInt().toFloat() },
        modifier = Modifier.semantics { contentDescription = "Preset strength" },
    )
    Button(
        onClick = {
            state.commit(result)
            state.select(ScanMode.ADJUSTED)
            state.panel = null
        },
        colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
        shape = RoundedCornerShape(7.dp),
        modifier = Modifier.fillMaxWidth(),
    ) { Text("Apply preset ✓", fontWeight = FontWeight.SemiBold) }
}
