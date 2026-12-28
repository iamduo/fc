package studio.filmcomputer.android.ui

import android.Manifest
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import studio.filmcomputer.android.AppViewModel
import studio.filmcomputer.android.Route
import studio.filmcomputer.android.core.FilmRoll
import studio.filmcomputer.android.core.FilmStoragePaths
import studio.filmcomputer.android.core.Frame
import java.util.Locale

private enum class LibraryFilter(val label: String) {
    ALL("All"),
    ROLLS("Rolls"),
    SINGLES("Singles"),
    PICKS("Picks"),
}

@Composable
fun LibraryScreen(vm: AppViewModel) {
    val catalog = vm.catalog ?: return
    var filter by remember { mutableStateOf(LibraryFilter.ALL) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selecting by remember { mutableStateOf(false) }
    var showImportMenu by remember { mutableStateOf(false) }
    var showNewRollDialog by remember { mutableStateOf(false) }
    var showBackupDialog by remember { mutableStateOf(false) }
    var showCreditsDialog by remember { mutableStateOf(false) }
    var contextFrame by remember { mutableStateOf<Frame?>(null) }
    var renameRollTarget by remember { mutableStateOf<FilmRoll?>(null) }
    var addToRollTargetIds by remember { mutableStateOf<Set<String>?>(null) }
    var recipeTargetFrame by remember { mutableStateOf<Frame?>(null) }
    var confirmDeleteIds by remember { mutableStateOf<Set<String>?>(null) }

    val photoPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia()
    ) { uris -> vm.importUris(uris) }

    val filePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()
    ) { uris -> vm.importUris(uris) }

    val recipePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        val f = recipeTargetFrame
        if (uri != null && f != null) vm.loadRecipeFromUri(f, uri)
        recipeTargetFrame = null
    }

    val backupFolderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri: Uri? ->
        if (uri != null) vm.linkBackupFolder(uri)
    }

    val docsFolderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri: Uri? ->
        if (uri != null) vm.linkDocumentsBackupFolder(uri)
    }

    val mediaPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            vm.restoreFromExternalStorage()
        } else {
            // Fall back to SAF folder picker if media permission was declined
            backupFolderPicker.launch(vm.editBackup.initialPickerUri())
        }
    }

    fun triggerRestorePhotos() {
        if (vm.linkedFolderPath != null || vm.hasMediaReadPermission()) {
            vm.restoreFromExternalStorage()
        } else {
            val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.READ_MEDIA_IMAGES
            } else {
                Manifest.permission.READ_EXTERNAL_STORAGE
            }
            mediaPermissionLauncher.launch(perm)
        }
    }

    LaunchedEffect(vm.isReady) {
        if (vm.isReady) vm.refreshExternalRecoveryState(autoRestoreIfEmpty = true)
    }

    val rolledIds = remember(vm.index) { vm.index.rolls.flatMap { it.frames }.toSet() }
    val singles = remember(vm.frames, rolledIds) { vm.frames.filter { it.id !in rolledIds } }
    val displayedFrames = remember(vm.frames, singles, filter, vm.index.picks) {
        when (filter) {
            LibraryFilter.ALL -> vm.frames
            LibraryFilter.ROLLS -> emptyList()
            LibraryFilter.SINGLES -> singles
            LibraryFilter.PICKS -> vm.frames.filter { it.id in vm.index.picks }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(FcColors.Stage)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        // Top bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (selecting) {
                IconButton(onClick = { selecting = false; selectedIds = emptySet() }) {
                    Icon(Icons.Default.Close, contentDescription = "Cancel", tint = FcColors.Ink)
                }
                Text(
                    "${selectedIds.size} selected",
                    fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = FcColors.Ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    onClick = { if (selectedIds.isNotEmpty()) addToRollTargetIds = selectedIds },
                    enabled = selectedIds.isNotEmpty(),
                ) { Text("Add to roll", color = FcColors.Marker) }
                IconButton(
                    onClick = { if (selectedIds.isNotEmpty()) confirmDeleteIds = selectedIds },
                    enabled = selectedIds.isNotEmpty(),
                ) { Icon(Icons.Default.Delete, contentDescription = "Delete", tint = FcColors.Danger) }
            } else {
                Row(
                    modifier = Modifier.weight(1f),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    FilmComputerMark(size = 23.dp)
                    Text(
                        "Film Computer",
                        fontSize = 20.sp,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = (-0.55).sp,
                        color = FcColors.Ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                // Quiet darkroom Shoot action matching iPad LibraryBrowser chrome
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                    modifier = Modifier
                        .height(40.dp)
                        .clickable { vm.openCamera() }
                        .padding(horizontal = 10.dp),
                ) {
                    DarkroomShutterIcon(size = 16.dp)
                    Text(
                        "Shoot",
                        fontSize = 15.sp,
                        fontWeight = FontWeight.Medium,
                        color = FcColors.Ink,
                    )
                }

                Box(modifier = Modifier.width(0.5.dp).height(20.dp).background(FcColors.Rule))

                Box {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                        modifier = Modifier
                            .height(40.dp)
                            .clickable { showImportMenu = true }
                            .padding(start = 10.dp, end = 4.dp),
                    ) {
                        Icon(Icons.Default.Add, contentDescription = "Import", tint = FcColors.Marker, modifier = Modifier.size(18.dp))
                        Text(
                            "Import",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium,
                            color = FcColors.Ink,
                        )
                    }
                    DropdownMenu(
                        expanded = showImportMenu,
                        onDismissRequest = { showImportMenu = false },
                        containerColor = FcColors.PanelElevated,
                    ) {
                        DropdownMenuItem(
                            text = { Text("Import from Files (RAW / TIFF)", color = FcColors.Ink) },
                            leadingIcon = { Icon(Icons.Default.FolderOpen, null, tint = FcColors.Silver) },
                            onClick = {
                                showImportMenu = false
                                filePicker.launch(arrayOf("*/*"))
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("Import from Photos", color = FcColors.Ink) },
                            leadingIcon = { Icon(Icons.Default.PhotoLibrary, null, tint = FcColors.Silver) },
                            onClick = {
                                showImportMenu = false
                                photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("New roll", color = FcColors.Ink) },
                            leadingIcon = { Icon(Icons.Default.Add, null, tint = FcColors.Marker) },
                            onClick = {
                                showImportMenu = false
                                showNewRollDialog = true
                            },
                        )
                        if (vm.frames.isNotEmpty()) {
                            DropdownMenuItem(
                                text = { Text("Select frames", color = FcColors.Ink) },
                                leadingIcon = { Icon(Icons.Default.CheckCircle, null, tint = FcColors.Silver) },
                                onClick = {
                                    showImportMenu = false
                                    selecting = true
                                },
                            )
                        }
                        DropdownMenuItem(
                            text = { Text("Storage & Edit Backup", color = FcColors.Ink) },
                            leadingIcon = { Icon(Icons.Default.CloudDone, null, tint = FcColors.Marker) },
                            onClick = {
                                showImportMenu = false
                                showBackupDialog = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text("Software credits", color = FcColors.Silver) },
                            leadingIcon = { Icon(Icons.Default.MoreVert, null, tint = FcColors.SilverDim) },
                            onClick = {
                                showImportMenu = false
                                showCreditsDialog = true
                            },
                        )
                    }
                }
            }
        }

        HairlineDivider()

        // Filter bar
        Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp)) {
            LibraryFilter.entries.forEach { tab ->
                PanelOption(
                    title = tab.label,
                    selected = filter == tab,
                    modifier = Modifier.weight(1f),
                    isTab = true,
                ) { filter = tab }
            }
        }

        vm.importProgress?.let { msg ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(FcColors.PanelElevated)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            ) {
                Text(msg, fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.Marker)
            }
        }

        if (vm.importProgress == null && vm.frames.isNotEmpty() && vm.recoverableExternalCount > 0 && !vm.dismissedRecoveryBanner) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(FcColors.PanelElevated)
                    .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "${vm.recoverableExternalCount} photo(s) in Pictures/Film Computer not in Library",
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    onClick = { triggerRestorePhotos() },
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                ) {
                    Text("Restore", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Marker)
                }
                IconButton(onClick = { vm.dismissRecoveryBanner() }, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = FcColors.SilverDim, modifier = Modifier.size(16.dp))
                }
            }
        }

        if (vm.importProgress == null && vm.frames.isNotEmpty() && vm.needsDocumentsSidecarRecovery) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(FcColors.PanelElevated)
                    .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "Saved .film.json edits may be in Documents/Film Computer/",
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.Silver,
                    modifier = Modifier.weight(1f),
                )
                TextButton(
                    onClick = { docsFolderPicker.launch(vm.editBackup.initialDocumentsPickerUri()) },
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                ) {
                    Text("Recover edits", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Marker)
                }
                IconButton(onClick = { vm.dismissDocumentsSidecarRecovery() }, modifier = Modifier.size(28.dp)) {
                    Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = FcColors.SilverDim, modifier = Modifier.size(16.dp))
                }
            }
        }

        if (vm.frames.isEmpty() && vm.index.rolls.isEmpty()) {
            EmptyLibraryState(
                recoverableCount = vm.recoverableExternalCount,
                onShoot = { vm.openCamera() },
                onRestore = { triggerRestorePhotos() },
                onImportFiles = { filePicker.launch(arrayOf("*/*")) },
                onImportPhotos = { photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
            )
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                contentPadding = PaddingValues(10.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                if ((filter == LibraryFilter.ALL || filter == LibraryFilter.ROLLS) && vm.index.rolls.isNotEmpty()) {
                    item(span = { GridItemSpan(3) }) {
                        SectionCaption("Rolls", modifier = Modifier.padding(top = 6.dp, bottom = 6.dp, start = 2.dp))
                    }
                    items(vm.index.rolls, key = { "roll_${it.id}" }) { roll ->
                        RollCard(
                            roll = roll,
                            vm = vm,
                            onClick = { vm.route = Route.RollDetail(roll.id) },
                            onLongClick = { renameRollTarget = roll },
                        )
                    }
                }

                if (displayedFrames.isNotEmpty()) {
                    if (filter == LibraryFilter.ALL && vm.index.rolls.isNotEmpty()) {
                        item(span = { GridItemSpan(3) }) {
                            SectionCaption("All frames", modifier = Modifier.padding(top = 14.dp, bottom = 6.dp, start = 2.dp))
                        }
                    }
                    items(displayedFrames, key = { it.id }) { frame ->
                        FrameTile(
                            frame = frame,
                            vm = vm,
                            selected = frame.id in selectedIds,
                            selecting = selecting,
                            picked = frame.id in vm.index.picks,
                            onClick = {
                                if (selecting) {
                                    selectedIds = if (frame.id in selectedIds) selectedIds - frame.id else selectedIds + frame.id
                                } else {
                                    vm.openDevelop(frame.id, displayedFrames.map { it.id })
                                }
                            },
                            onLongClick = {
                                if (!selecting) contextFrame = frame
                            },
                        )
                    }
                }
            }
        }
    }

    if (showNewRollDialog) {
        NewRollDialog(
            vm = vm,
            onDismiss = { showNewRollDialog = false },
            onCreate = { name, stockId ->
                val roll = vm.createRoll(name, stockId)
                showNewRollDialog = false
                vm.route = Route.RollDetail(roll.id)
            },
        )
    }

    renameRollTarget?.let { roll ->
        RenameRollDialog(
            initial = roll.name,
            onDismiss = { renameRollTarget = null },
            onRename = { vm.renameRoll(roll.id, it); renameRollTarget = null },
        )
    }

    contextFrame?.let { frame ->
        val edit = vm.editFor(frame)
        val isRaw = frame.isRaw(catalog)
        AlertDialog(
            onDismissRequest = { contextFrame = null },
            containerColor = FcColors.Panel,
            title = { Text(frame.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        "${frame.width} × ${frame.height} · ${String.format(Locale.US, "%.1f", frame.megapixels)} MP · ${if (isRaw) "RAW" else frame.extension.uppercase()}",
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        color = FcColors.Silver,
                    )
                    Text("Film: ${edit.stockName(catalog)}", fontSize = 13.sp, color = FcColors.Silver)
                    HairlineDivider(Modifier.padding(vertical = 4.dp))
                    TextButton(onClick = { vm.togglePick(frame.id); contextFrame = null }) {
                        Text(if (frame.id in vm.index.picks) "Remove pick flag" else "Flag as pick", color = FcColors.Ink)
                    }
                    TextButton(onClick = { addToRollTargetIds = setOf(frame.id); contextFrame = null }) {
                        Text("Add to roll…", color = FcColors.Ink)
                    }
                    if (vm.index.rollFor(frame.id) != null) {
                        TextButton(onClick = { vm.makeSingles(listOf(frame.id)); contextFrame = null }) {
                            Text("Remove from roll (make single)", color = FcColors.Ink)
                        }
                    }
                    TextButton(onClick = {
                        recipeTargetFrame = frame
                        contextFrame = null
                        recipePicker.launch(arrayOf("application/json", "*/*"))
                    }) { Text("Load .film.json recipe…", color = FcColors.Ink) }
                    TextButton(onClick = {
                        vm.updateEdit(frame) { frame.freshEdit(catalog) }
                        contextFrame = null
                    }) { Text("Reset edits", color = FcColors.Marker) }
                    TextButton(onClick = {
                        confirmDeleteIds = setOf(frame.id)
                        contextFrame = null
                    }) { Text("Delete from Library", color = FcColors.Danger) }
                }
            },
            confirmButton = { TextButton(onClick = { contextFrame = null }) { Text("Close") } },
        )
    }

    addToRollTargetIds?.let { ids ->
        AlertDialog(
            onDismissRequest = { addToRollTargetIds = null },
            containerColor = FcColors.Panel,
            title = { Text("Add to roll") },
            text = {
                Column {
                    if (vm.index.rolls.isEmpty()) {
                        Text("No rolls yet. Create a new roll first.", color = FcColors.Silver)
                    } else {
                        vm.index.rolls.forEach { roll ->
                            TextButton(
                                onClick = {
                                    vm.addFramesToRoll(roll.id, ids)
                                    addToRollTargetIds = null
                                    selecting = false
                                    selectedIds = emptySet()
                                },
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text("${roll.name} (${roll.frames.size})", color = FcColors.Ink)
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val roll = vm.createRoll(vm.index.nextRollName(), "negative", ids.toList())
                    addToRollTargetIds = null
                    selecting = false
                    selectedIds = emptySet()
                    vm.showMessage("Created ${roll.name}")
                }) { Text("New roll", color = FcColors.Marker) }
            },
            dismissButton = { TextButton(onClick = { addToRollTargetIds = null }) { Text("Cancel") } },
        )
    }

    confirmDeleteIds?.let { ids ->
        AlertDialog(
            onDismissRequest = { confirmDeleteIds = null },
            containerColor = FcColors.Panel,
            title = { Text("Delete ${ids.size} photograph(s)?") },
            text = { Text("Removes the local copy and edits from Film Computer. Originals in DCIM remain untouched.", color = FcColors.Silver) },
            confirmButton = {
                TextButton(onClick = {
                    vm.deleteFrames(ids)
                    confirmDeleteIds = null
                    selecting = false
                    selectedIds = emptySet()
                }) { Text("Delete", color = FcColors.Danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDeleteIds = null }) { Text("Cancel") } },
        )
    }

    if (showBackupDialog) {
        BackupSettingsDialog(
            vm = vm,
            onLinkFolder = { backupFolderPicker.launch(vm.editBackup.initialPickerUri()) },
            onRestorePhotos = { triggerRestorePhotos() },
            onRecoverDocsEdits = { docsFolderPicker.launch(vm.editBackup.initialDocumentsPickerUri()) },
            onDismiss = { showBackupDialog = false },
        )
    }

    if (showCreditsDialog) {
        val text = remember {
            vm.materials.readAssetText("LibRaw-COPYRIGHT.txt") + "\n\n" +
                vm.materials.readAssetText("LibRaw-LICENSE.CDDL.txt").take(4000)
        }
        AlertDialog(
            onDismissRequest = { showCreditsDialog = false },
            containerColor = FcColors.Panel,
            title = { Text("Software credits") },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                    Text("Film Computer uses LibRaw 0.22.2 (CDDL-1.0 / LGPL-2.1).", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                    Spacer(Modifier.height(8.dp))
                    Text(text, fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = FcColors.Silver)
                }
            },
            confirmButton = { TextButton(onClick = { showCreditsDialog = false }) { Text("Close") } },
        )
    }
}

@Composable
fun RollDetailScreen(vm: AppViewModel, rollId: String) {
    val roll = vm.index.rolls.firstOrNull { it.id == rollId }
    if (roll == null) {
        LaunchedEffect(Unit) { vm.route = Route.Library }
        return
    }
    val catalog = vm.catalog ?: return
    val stockName = catalog.stockById(roll.stockId)?.name ?: roll.stockId
    var picksOnly by remember { mutableStateOf(false) }
    var showRename by remember { mutableStateOf(false) }
    val rollFrames = remember(roll.frames, vm.frames, picksOnly, vm.index.picks) {
        roll.frames.mapNotNull { vm.frameById(it) }
            .filter { !picksOnly || it.id in vm.index.picks }
    }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        vm.importUris(uris, targetRollId = roll.id, openIfSingle = false)
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(FcColors.Stage)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = { vm.route = Route.Library }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = FcColors.Ink)
            }
            Column(modifier = Modifier.weight(1f).clickable { showRename = true }) {
                Text(roll.name, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = FcColors.Ink)
                Text("$stockName · ${roll.frames.size} frames", fontSize = 12.sp, fontFamily = FontFamily.Monospace, color = FcColors.SilverDim)
            }
            TextButton(onClick = {
                vm.setCameraActiveRoll(roll.id)
                vm.updateCameraEdit { it.copy(index = catalog.indexOfStock(roll.stockId), paper = null) }
                vm.openCamera()
            }) { Text("Shoot into", color = FcColors.Marker, fontSize = 12.sp) }
            IconButton(onClick = { filePicker.launch(arrayOf("*/*")) }) {
                Icon(Icons.Default.Add, contentDescription = "Add", tint = FcColors.Ink)
            }
        }

        Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            PanelOption("All (${roll.frames.size})", !picksOnly, Modifier.weight(1f), isTab = true) { picksOnly = false }
            PanelOption("Picks", picksOnly, Modifier.weight(1f), isTab = true) { picksOnly = true }
        }

        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(10.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            items(rollFrames, key = { it.id }) { frame ->
                FrameTile(
                    frame = frame,
                    vm = vm,
                    selected = false,
                    selecting = false,
                    picked = frame.id in vm.index.picks,
                    onClick = { vm.openDevelop(frame.id, rollFrames.map { it.id }) },
                    onLongClick = {},
                )
            }
        }
    }

    if (showRename) {
        RenameRollDialog(
            initial = roll.name,
            onDismiss = { showRename = false },
            onRename = { vm.renameRoll(roll.id, it); showRename = false },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RollCard(roll: FilmRoll, vm: AppViewModel, onClick: () -> Unit, onLongClick: () -> Unit) {
    val coverFrame = roll.frames.firstOrNull()?.let { vm.frameById(it) }
    val stockName = vm.catalog?.stockById(roll.stockId)?.name ?: roll.stockId
    if (coverFrame != null) LaunchedEffect(coverFrame.id) { vm.ensureThumb(coverFrame) }
    val bmp = coverFrame?.let { vm.thumbs[it.id] }

    Column(
        modifier = Modifier
            .clip(RoundedCornerShape(4.dp))
            .background(FcColors.Panel)
            .border(0.5.dp, FcColors.Rule, RoundedCornerShape(4.dp))
            .combinedClickable(onClick = onClick, onLongClick = onLongClick),
    ) {
        Box(modifier = Modifier.fillMaxWidth().aspectRatio(1f).background(FcColors.Surround)) {
            if (bmp != null) {
                Image(bmp.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            }
            Text(
                "${roll.frames.size}",
                fontSize = 10.sp,
                fontFamily = FontFamily.Monospace,
                color = FcColors.Ink,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(4.dp)
                    .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(3.dp))
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            )
        }
        Column(modifier = Modifier.padding(6.dp)) {
            Text(roll.name, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = FcColors.Ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(stockName, fontSize = 10.sp, color = FcColors.SilverDim, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FrameTile(
    frame: Frame,
    vm: AppViewModel,
    selected: Boolean,
    selecting: Boolean,
    picked: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
) {
    LaunchedEffect(frame.id) { vm.ensureThumb(frame) }
    val bmp = vm.thumbs[frame.id]
    val isRaw = vm.catalog?.let { frame.isRaw(it) } == true

    Box(
        modifier = Modifier
            .aspectRatio(1f)
            .background(FcColors.Surround)
            .border(if (selected) 2.dp else 0.5.dp, if (selected) FcColors.Marker else Color.Transparent)
            .combinedClickable(onClick = onClick, onLongClick = onLongClick),
    ) {
        if (bmp != null) {
            Image(bmp.asImageBitmap(), frame.name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
        if (isRaw) {
            Text(
                "RAW",
                fontSize = 9.sp,
                fontFamily = FontFamily.Monospace,
                color = FcColors.Silver,
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(4.dp)
                    .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(2.dp))
                    .padding(horizontal = 3.dp, vertical = 1.dp),
            )
        }
        if (picked) {
            Icon(
                Icons.Default.Flag,
                contentDescription = "Pick",
                tint = FcColors.Marker,
                modifier = Modifier.align(Alignment.TopEnd).padding(4.dp).size(14.dp),
            )
        }
        if (selecting) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(5.dp)
                    .size(18.dp)
                    .clip(CircleShape)
                    .background(if (selected) FcColors.Marker else Color.Black.copy(alpha = 0.5f))
                    .border(1.dp, Color.White, CircleShape),
            )
        }
    }
}

@Composable
private fun EmptyLibraryState(
    recoverableCount: Int,
    onShoot: () -> Unit,
    onRestore: () -> Unit,
    onImportFiles: () -> Unit,
    onImportPhotos: () -> Unit,
) {
    val hasRecovery = recoverableCount > 0
    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text("Photographs", fontSize = 22.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.55).sp, color = FcColors.Ink)
        Spacer(Modifier.height(10.dp))
        Text(
            "Shoot a frame or import photographs to start a roll.",
            fontSize = 13.sp,
            color = FcColors.Silver,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(26.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .background(FcColors.Panel)
                .border(0.8.dp, FcColors.RuleStrong)
                .clickable(onClick = onShoot)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            DarkroomShutterIcon(size = 17.dp)
            Spacer(Modifier.width(10.dp))
            Text("Open Spectral Camera", fontSize = 14.sp, fontWeight = FontWeight.Medium, color = FcColors.Ink)
        }
        Spacer(Modifier.height(8.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(46.dp)
                .background(if (hasRecovery) FcColors.PanelElevated else FcColors.Stage)
                .border(0.8.dp, if (hasRecovery) FcColors.Marker.copy(alpha = 0.7f) else FcColors.Rule)
                .clickable(onClick = onRestore)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Default.CloudDone, contentDescription = null, tint = if (hasRecovery) FcColors.Marker else FcColors.Silver, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                if (hasRecovery) "Restore $recoverableCount previous photo(s)" else "Restore from Film Computer folder",
                color = FcColors.Ink,
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
            )
        }
        Spacer(Modifier.height(8.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(46.dp)
                .background(FcColors.Stage)
                .border(0.5.dp, FcColors.Rule)
                .clickable(onClick = onImportFiles)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("Import RAW / TIFF from Files", color = FcColors.Silver, fontSize = 14.sp)
        }
        Spacer(Modifier.height(4.dp))
        TextButton(onClick = onImportPhotos) {
            Text("Import from Photos", color = FcColors.SilverDim, fontSize = 13.sp)
        }
    }
}

@Composable
private fun NewRollDialog(vm: AppViewModel, onDismiss: () -> Unit, onCreate: (String, String) -> Unit) {
    val catalog = vm.catalog ?: return
    var name by remember { mutableStateOf(vm.index.nextRollName()) }
    var stockId by remember { mutableStateOf("negative") }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = FcColors.Panel,
        title = { Text("New roll") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("Roll name") }, singleLine = true)
                SectionCaption("Starting stock")
                Column(modifier = Modifier.height(210.dp).verticalScroll(rememberScrollState())) {
                    catalog.groupedStocks().forEach { (title, entries) ->
                        if (title == "Under Review") {
                            SectionCaption("$title (${entries.size})", Modifier.padding(top = 6.dp, bottom = 2.dp))
                            catalog.underReviewSubgroups().forEach { (cat, sub) ->
                                Text(
                                    "${cat.title.uppercase()} (${sub.size})",
                                    fontSize = 9.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = FcColors.SilverDim,
                                    modifier = Modifier.padding(top = 4.dp, bottom = 2.dp),
                                )
                                sub.forEach { (_, s) ->
                                    PanelOption(s.name, s.id == stockId, Modifier.fillMaxWidth()) { stockId = s.id }
                                }
                            }
                        } else {
                            SectionCaption(title, Modifier.padding(top = 6.dp, bottom = 2.dp))
                            entries.forEach { (_, s) ->
                                PanelOption(s.name, s.id == stockId, Modifier.fillMaxWidth()) { stockId = s.id }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onCreate(name, stockId) }) { Text("Create", color = FcColors.Marker) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
private fun BackupSettingsDialog(
    vm: AppViewModel,
    onLinkFolder: () -> Unit,
    onRestorePhotos: () -> Unit,
    onRecoverDocsEdits: () -> Unit,
    onDismiss: () -> Unit,
) {
    val linked = vm.linkedFolderPath
    val linkedDocs = vm.linkedDocsPath
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = FcColors.Panel,
        title = { Text("Storage & Edit Backup") },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SectionCaption("RAW Edit Sidecars (.film.json)")
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(FcColors.Surround)
                        .border(0.5.dp, if (linked != null) FcColors.Marker else FcColors.Rule)
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        if (linked != null) "Side-by-side linked: $linked"
                        else "Automatic mirror: ${FilmStoragePaths.DOCS_ROOT}",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (linked != null) FcColors.Marker else FcColors.Ink,
                    )
                    Text(
                        if (linked != null) {
                            "Every RAW edit writes .film.json beside its DNG in Camera/RAW/ and Roll/, plus Library/index.json & virtual_stocks.json. Copy this one folder to back up everything."
                        } else {
                            "Live edits auto-mirror to ${FilmStoragePaths.DOCS_ROOT} and Google Cloud Backup. Link ${FilmStoragePaths.ROOT} below to keep .film.json literally side-by-side next to every RAW."
                        },
                        fontSize = 11.sp,
                        color = FcColors.Silver,
                    )
                }

                Button(
                    onClick = { onDismiss(); onLinkFolder() },
                    colors = ButtonDefaults.buttonColors(containerColor = FcColors.Marker, contentColor = Color.Black),
                    shape = RoundedCornerShape(3.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        if (linked != null) "Change linked folder" else "Link Pictures/Film Computer/",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(
                        onClick = { onDismiss(); onRestorePhotos() },
                        shape = RoundedCornerShape(3.dp),
                        modifier = Modifier.weight(1f),
                    ) {
                        Text("Restore photos", fontSize = 11.sp, color = FcColors.Ink)
                    }
                    if (linked != null) {
                        OutlinedButton(
                            onClick = { vm.unlinkBackupFolder() },
                            shape = RoundedCornerShape(3.dp),
                            modifier = Modifier.weight(1f),
                        ) {
                            Text("Unlink", fontSize = 11.sp, color = FcColors.Silver)
                        }
                    }
                }

                OutlinedButton(
                    onClick = {
                        onDismiss()
                        if (linkedDocs != null) vm.recoverSidecarsFromBackup()
                        else onRecoverDocsEdits()
                    },
                    shape = RoundedCornerShape(3.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        if (linkedDocs != null) "Re-apply .film.json edits ($linkedDocs)"
                        else "Recover .film.json edits from Documents/Film Computer/",
                        fontSize = 11.sp,
                        color = FcColors.Ink,
                    )
                }

                OutlinedButton(
                    onClick = { vm.syncLibraryRawsToExternal(); onDismiss() },
                    shape = RoundedCornerShape(3.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text("Sync all RAWs & edits now", fontSize = 12.sp, color = FcColors.Ink)
                }

                HairlineDivider()
                SectionCaption("Active Folders")
                Text(
                    "• ${FilmStoragePaths.ROLL} — imported originals\n" +
                        "• ${FilmStoragePaths.EXPORTS} — Develop exports\n" +
                        "• ${FilmStoragePaths.CAMERA_RAW} — Camera .dng\n" +
                        "• ${FilmStoragePaths.CAMERA_DEVELOPED} — Camera HEIC/JPEG\n" +
                        "• Android Cloud Backup — edits, rolls & Stock Lab stocks only",
                    fontSize = 10.sp,
                    fontFamily = FontFamily.Monospace,
                    color = FcColors.SilverDim,
                )
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Done", color = FcColors.Marker) } },
    )
}

@Composable
private fun RenameRollDialog(initial: String, onDismiss: () -> Unit, onRename: (String) -> Unit) {
    var name by remember { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = FcColors.Panel,
        title = { Text("Rename roll") },
        text = { OutlinedTextField(value = name, onValueChange = { name = it }, singleLine = true) },
        confirmButton = { TextButton(onClick = { onRename(name) }) { Text("Save", color = FcColors.Marker) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
