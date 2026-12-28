package studio.filmcomputer.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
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
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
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

// Keep a separate file per item. A damaged or newer record must never be rewritten
// just because another proof was saved or renamed.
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
        // Stock indices may move when the catalog grows. Match the stable stock and revision first.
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

    // Restoring this stock's outputs must preserve newer work on unrelated stocks.
    fun restored(proof: Edit, current: Edit): Edit {
        require(proof.scanStockKey(stock) == stockKey && proof.index == current.index)
        val prefix = "$stockKey::"
        return proof.copy(scans = current.scans.filterKeys { !it.startsWith(prefix) } +
            proof.scans.filterKeys { it.startsWith(prefix) })
    }
}

private enum class SavedAction { LIST, SAVE, RENAME, DELETE, MIX }

@Composable
internal fun SavedScans(vm: AppViewModel, frame: Frame, state: ScanState) {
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

    Dialog(onDismissRequest = ::back, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.padding(12.dp).widthIn(max = 520.dp).fillMaxWidth().imePadding(),
            shape = RoundedCornerShape(18.dp), color = FcColors.Panel) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                PanelHeading(when (action) {
                    SavedAction.LIST -> if (proofs) "Proofs" else "Finish presets"
                    SavedAction.SAVE -> "Save $noun"
                    SavedAction.RENAME -> "Rename $noun"
                    SavedAction.DELETE -> "Delete $noun?"
                    SavedAction.MIX -> item?.name.orEmpty()
                }) {
                    TextButton(onClick = ::back, enabled = !busy) {
                        Text(if (action == SavedAction.LIST) "Done" else "Cancel")
                    }
                }
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = FcColors.Danger, fontSize = 13.sp) }
                if (action == SavedAction.LIST) {
                    LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth()) {
                        item {
                            Text(if (proofs) "This frame · ${state.entry.stockName(vm.engine.catalog)}"
                                else "Use a saved finish on any stock or output.", style = MaterialTheme.typography.bodySmall)
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Button(onClick = {
                                    name = ""
                                    selected = null
                                    action = SavedAction.SAVE
                                }, enabled = !busy && (!proofs || !state.draft.assisted || state.decision != null),
                                    modifier = Modifier.testTag("scan-save-$noun")) { Text("Save $noun") }
                                if (proofs && state.pinned != null) {
                                    TextButton(onClick = { state.unpinProof() }) { Text("Unpin") }
                                }
                            }
                            if (rows.isEmpty() && !busy && error == null) {
                                Text("No saved ${noun}s yet.", style = MaterialTheme.typography.bodySmall,
                                    modifier = Modifier.padding(vertical = 10.dp))
                            }
                        }
                        items(rows, key = { it.id }) { row ->
                            HairlineDivider()
                            val proof = row.proof
                            val usable = proof != null || row.preset != null
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(row.name, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    val label = when {
                                        !usable -> "Unavailable in this version"
                                        proof != null -> PrintPaper.fromCode(proof.scanOutputId(state.stock))?.label ?: "Lab Scan"
                                        else -> null
                                    }
                                    label?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                                }
                                IconButton(onClick = {
                                    selected = row
                                    name = row.name
                                    action = SavedAction.RENAME
                                }, enabled = usable) { Icon(Icons.Default.Edit, "Rename " + row.name) }
                                IconButton(onClick = {
                                    selected = row
                                    action = SavedAction.DELETE
                                }) { Icon(Icons.Default.Delete, "Delete " + row.name, tint = FcColors.Silver) }
                            }
                            if (proof != null) {
                                Row {
                                    TextButton(onClick = {
                                        state.pinned = proof
                                        state.pinName = row.name
                                        state.select(ScanMode.PINNED)
                                        state.panel = null
                                    }) { Text("Pin & Compare") }
                                    TextButton(onClick = {
                                        state.change(archive.restored(proof, state.draft))
                                        state.select(ScanMode.ADJUSTED)
                                        state.panel = null
                                    }) { Text("Restore") }
                                }
                            } else if (row.preset != null) {
                                TextButton(onClick = {
                                    selected = row
                                    action = SavedAction.MIX
                                }) { Text("Use preset") }
                            }
                        }
                    }
                } else {
                    Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        when (action) {
                            SavedAction.SAVE, SavedAction.RENAME -> {
                                val duplicate = rows.any { it.id != item?.id && it.name.equals(name.trim(), ignoreCase = true) }
                                val ready = name.isNotBlank() && !duplicate && !busy
                                OutlinedTextField(name, onValueChange = { name = it.take(64) }, singleLine = true,
                                    label = { Text("Name") }, enabled = !busy, isError = duplicate,
                                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                    keyboardActions = KeyboardActions(onDone = { if (ready) update() }),
                                    modifier = Modifier.fillMaxWidth().testTag("scan-saved-name"))
                                if (duplicate) Text("This name is already in use.", color = FcColors.Danger)
                                Button(onClick = ::update, enabled = ready) {
                                    Text(if (action == SavedAction.SAVE) "Save" else "Rename")
                                }
                            }
                            SavedAction.DELETE -> {
                                Text("Remove “${item?.name}” from saved ${noun}s? Your working edit will stay as it is.")
                                TextButton(onClick = ::update, enabled = !busy) { Text("Delete $noun", color = FcColors.Danger) }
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
    val entry = remember(state) { state.committed }
    var amount by remember(target) { mutableFloatStateOf(100f) }
    val result = if (amount == 100f) target else entry.blended(target, amount / 100.0)
    DisposableEffect(state, result) {
        state.preview(result)
        onDispose { state.cancelPreview() }
    }
    state.previewBitmap?.let {
        Image(it.asImageBitmap(), "Preset preview", Modifier.fillMaxWidth().height(152.dp).background(FcColors.Stage))
    }
    Text("Strength · ${amount.roundToInt()}%")
    Slider(amount, { amount = it.roundToInt().toFloat() }, valueRange = 0f..100f,
        modifier = Modifier.semantics { contentDescription = "Preset strength" })
    Button(onClick = {
        state.commit(result)
        state.select(ScanMode.ADJUSTED)
        state.panel = null
    }) { Text("Apply preset") }
}
