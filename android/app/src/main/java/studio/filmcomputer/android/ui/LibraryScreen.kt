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
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.foundation.lazy.grid.itemsIndexed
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
    val palette = LocalOpticalPalette.current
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
        ActivityResultContracts.PickMultipleVisualMedia(),
    ) { uris -> vm.importUris(uris) }

    val filePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris -> vm.importUris(uris) }

    val recipePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri: Uri? ->
        val f = recipeTargetFrame
        if (uri != null && f != null) vm.loadRecipeFromUri(f, uri)
        recipeTargetFrame = null
    }

    val backupFolderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree(),
    ) { uri: Uri? ->
        if (uri != null) vm.linkBackupFolder(uri)
    }

    val docsFolderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree(),
    ) { uri: Uri? ->
        if (uri != null) vm.linkDocumentsBackupFolder(uri)
    }

    val mediaPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            vm.restoreFromExternalStorage()
        } else {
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

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.bg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Swiss hairline architectural top bar
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail),
            ) {
                val wide = maxWidth >= 560.dp
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(54.dp)
                        .padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (selecting) {
                        IconButton(onClick = { selecting = false; selectedIds = emptySet() }) {
                            Icon(Icons.Default.Close, contentDescription = "Cancel", tint = palette.ink)
                        }
                        Text(
                            "${selectedIds.size} SELECTED",
                            fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.SemiBold,
                            letterSpacing = 0.8.sp,
                            color = palette.ink,
                            modifier = Modifier.weight(1f),
                        )
                        OpticalModeToggleButton(compact = !wide)
                    } else {
                        Row(
                            modifier = Modifier.weight(1f),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(9.dp),
                        ) {
                            FilmComputerMark(size = 20.dp)
                            Text(
                                "Film Computer",
                                fontSize = 16.sp,
                                fontWeight = FontWeight.Medium,
                                letterSpacing = (-0.4).sp,
                                color = palette.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }

                        OpticalModeToggleButton(compact = !wide)

                        Box(
                            modifier = Modifier
                                .padding(horizontal = 4.dp)
                                .width(1.dp)
                                .height(16.dp)
                                .background(palette.lineStrong),
                        )

                        // Quiet darkroom Shoot trigger
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable { vm.openCamera() }
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                        ) {
                            DarkroomShutterIcon(size = 15.dp)
                            if (wide) {
                                Text("Shoot", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = palette.ink)
                            }
                        }

                        Box {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .background(palette.invBg)
                                    .clickable { showImportMenu = true }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                            ) {
                                Icon(Icons.Default.Add, contentDescription = "Import", tint = palette.invInk, modifier = Modifier.size(15.dp))
                                Text(
                                    "Import",
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = palette.invInk,
                                )
                            }
                            DropdownMenu(
                                expanded = showImportMenu,
                                onDismissRequest = { showImportMenu = false },
                                containerColor = palette.rail,
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Import from Files (RAW / TIFF)", color = palette.ink) },
                                    leadingIcon = { Icon(Icons.Default.FolderOpen, null, tint = palette.ink2) },
                                    onClick = {
                                        showImportMenu = false
                                        filePicker.launch(arrayOf("*/*"))
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Import from Photos", color = palette.ink) },
                                    leadingIcon = { Icon(Icons.Default.PhotoLibrary, null, tint = palette.ink2) },
                                    onClick = {
                                        showImportMenu = false
                                        photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("New roll", color = palette.ink) },
                                    leadingIcon = { Icon(Icons.Default.Add, null, tint = palette.signal) },
                                    onClick = {
                                        showImportMenu = false
                                        showNewRollDialog = true
                                    },
                                )
                                if (vm.frames.isNotEmpty()) {
                                    DropdownMenuItem(
                                        text = { Text("Select frames", color = palette.ink) },
                                        leadingIcon = { Icon(Icons.Default.CheckCircle, null, tint = palette.ink2) },
                                        onClick = {
                                            showImportMenu = false
                                            selecting = true
                                        },
                                    )
                                }
                                DropdownMenuItem(
                                    text = { Text("Storage & Edit Backup", color = palette.ink) },
                                    leadingIcon = { Icon(Icons.Default.CloudDone, null, tint = palette.signal) },
                                    onClick = {
                                        showImportMenu = false
                                        showBackupDialog = true
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Software credits", color = palette.ink2) },
                                    leadingIcon = { Icon(Icons.Default.MoreVert, null, tint = palette.ink3) },
                                    onClick = {
                                        showImportMenu = false
                                        showCreditsDialog = true
                                    },
                                )
                            }
                        }
                    }
                }
            }

            HairlineDivider()

            // Filter tabs on rail surface
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 12.dp),
            ) {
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
                        .background(palette.elev)
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                ) {
                    Text(msg, fontSize = 11.5.sp, fontFamily = FontFamily.Monospace, color = palette.signal)
                }
            }

            if (vm.importProgress == null && vm.frames.isNotEmpty() && vm.recoverableExternalCount > 0 && !vm.dismissedRecoveryBanner) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(palette.surface)
                        .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        "${vm.recoverableExternalCount} photo(s) in Pictures/Film Computer not in Library",
                        fontSize = 10.5.sp,
                        fontFamily = FontFamily.Monospace,
                        color = palette.ink2,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        onClick = { triggerRestorePhotos() },
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text("Restore", fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = palette.signal)
                    }
                    IconButton(onClick = { vm.dismissRecoveryBanner() }, modifier = Modifier.size(28.dp)) {
                        Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = palette.ink3, modifier = Modifier.size(16.dp))
                    }
                }
                HairlineDivider()
            }

            if (vm.importProgress == null && vm.frames.isNotEmpty() && vm.needsDocumentsSidecarRecovery) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(palette.surface)
                        .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        "Saved .film.json edits may be in Documents/Film Computer/",
                        fontSize = 10.5.sp,
                        fontFamily = FontFamily.Monospace,
                        color = palette.ink2,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(
                        onClick = { docsFolderPicker.launch(vm.editBackup.initialDocumentsPickerUri()) },
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 2.dp),
                    ) {
                        Text("Recover edits", fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = palette.signal)
                    }
                    IconButton(onClick = { vm.dismissDocumentsSidecarRecovery() }, modifier = Modifier.size(28.dp)) {
                        Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = palette.ink3, modifier = Modifier.size(16.dp))
                    }
                }
                HairlineDivider()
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
                BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
                    val wide = maxWidth >= 600.dp
                    val gridColumns = if (wide) 4 else 2
                    val rollSpan = if (wide) 2 else 2

                    LazyVerticalGrid(
                        columns = GridCells.Fixed(gridColumns),
                        contentPadding = PaddingValues(
                            start = 14.dp,
                            end = 14.dp,
                            top = 14.dp,
                            bottom = if (selecting) 92.dp else 28.dp,
                        ),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        // Architectural headline banner
                        item(span = { GridItemSpan(gridColumns) }) {
                            Column(modifier = Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
                                Text(
                                    text = "Photographs & Rolls",
                                    fontSize = 24.sp,
                                    fontWeight = FontWeight.Normal,
                                    letterSpacing = (-0.7).sp,
                                    color = palette.ink,
                                )
                                Spacer(Modifier.height(3.dp))
                                Text(
                                    text = "${vm.index.rolls.size} ROLLS · ${vm.frames.size} FRAMES · ${vm.index.picks.size} PICKS · 81λ ENGINE",
                                    fontSize = 9.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    letterSpacing = 1.0.sp,
                                    color = palette.ink2,
                                )
                                Spacer(Modifier.height(12.dp))
                                HairlineDivider()
                            }
                        }

                        if ((filter == LibraryFilter.ALL || filter == LibraryFilter.ROLLS) && vm.index.rolls.isNotEmpty()) {
                            item(span = { GridItemSpan(gridColumns) }) {
                                OpticalSectionHeader(
                                    index = "01",
                                    title = "Film rolls",
                                    trailing = "${vm.index.rolls.size} ARCHIVAL",
                                    modifier = Modifier.padding(top = 2.dp),
                                )
                            }
                            itemsIndexed(
                                items = vm.index.rolls,
                                key = { _, r -> "roll_${r.id}" },
                                span = { _, _ -> GridItemSpan(rollSpan) },
                            ) { _, roll ->
                                RollTriptychCard(
                                    roll = roll,
                                    vm = vm,
                                    onClick = { vm.route = Route.RollDetail(roll.id) },
                                    onLongClick = { renameRollTarget = roll },
                                )
                            }
                        }

                        if (displayedFrames.isNotEmpty()) {
                            item(span = { GridItemSpan(gridColumns) }) {
                                OpticalSectionHeader(
                                    index = if (filter == LibraryFilter.ALL && vm.index.rolls.isNotEmpty()) "02" else "01",
                                    title = when (filter) {
                                        LibraryFilter.SINGLES -> "Singles"
                                        LibraryFilter.PICKS -> "Flagged picks"
                                        else -> "Contact proofs"
                                    },
                                    trailing = "${displayedFrames.size} FRAMES",
                                    modifier = Modifier.padding(top = if (vm.index.rolls.isNotEmpty() && filter == LibraryFilter.ALL) 10.dp else 2.dp),
                                )
                            }
                            itemsIndexed(displayedFrames, key = { _, f -> f.id }) { idx, frame ->
                                ContactProofCard(
                                    frame = frame,
                                    frameNumber = String.format(Locale.US, "%02dA", idx + 1),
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
        }

        // Floating smoked-glass batch selection action dock
        if (selecting) {
            OpticalFloatingDock(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 18.dp),
            ) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color(0xFFF3F2EE))
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Text(
                        "${selectedIds.size} SEL",
                        fontSize = 9.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = 0.8.sp,
                        color = Color(0xFF0A0A0C),
                    )
                }
                OpticalDockButton(label = "Add to roll") {
                    if (selectedIds.isNotEmpty()) addToRollTargetIds = selectedIds
                }
                OpticalDockDivider()
                OpticalDockButton(label = "Delete", accent = selectedIds.isNotEmpty()) {
                    if (selectedIds.isNotEmpty()) confirmDeleteIds = selectedIds
                }
                OpticalDockButton(label = "Done") {
                    selecting = false
                    selectedIds = emptySet()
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
            containerColor = palette.rail,
            title = { Text(frame.name, maxLines = 1, overflow = TextOverflow.Ellipsis, color = palette.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        "${frame.width} × ${frame.height} · ${String.format(Locale.US, "%.1f", frame.megapixels)} MP · ${if (isRaw) "RAW" else frame.extension.uppercase()}",
                        fontSize = 11.5.sp,
                        fontFamily = FontFamily.Monospace,
                        color = palette.ink2,
                    )
                    Text("Film: ${edit.stockName(catalog)}", fontSize = 13.sp, color = palette.ink2)
                    HairlineDivider(Modifier.padding(vertical = 4.dp))
                    TextButton(onClick = { vm.togglePick(frame.id); contextFrame = null }) {
                        Text(if (frame.id in vm.index.picks) "Remove pick flag" else "Flag as pick", color = palette.ink)
                    }
                    TextButton(onClick = { addToRollTargetIds = setOf(frame.id); contextFrame = null }) {
                        Text("Add to roll…", color = palette.ink)
                    }
                    if (vm.index.rollFor(frame.id) != null) {
                        TextButton(onClick = { vm.makeSingles(listOf(frame.id)); contextFrame = null }) {
                            Text("Remove from roll (make single)", color = palette.ink)
                        }
                    }
                    TextButton(onClick = {
                        recipeTargetFrame = frame
                        contextFrame = null
                        recipePicker.launch(arrayOf("application/json", "*/*"))
                    }) { Text("Load .film.json recipe…", color = palette.ink) }
                    TextButton(onClick = {
                        vm.updateEdit(frame) { frame.freshEdit(catalog) }
                        contextFrame = null
                    }) { Text("Reset edits", color = palette.signal) }
                    TextButton(onClick = {
                        confirmDeleteIds = setOf(frame.id)
                        contextFrame = null
                    }) { Text("Delete from Library", color = palette.danger) }
                }
            },
            confirmButton = { TextButton(onClick = { contextFrame = null }) { Text("Close", color = palette.ink) } },
        )
    }

    addToRollTargetIds?.let { ids ->
        AlertDialog(
            onDismissRequest = { addToRollTargetIds = null },
            containerColor = palette.rail,
            title = { Text("Add to roll", color = palette.ink) },
            text = {
                Column {
                    if (vm.index.rolls.isEmpty()) {
                        Text("No rolls yet. Create a new roll first.", color = palette.ink2)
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
                                Text("${roll.name} (${roll.frames.size})", color = palette.ink)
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
                }) { Text("New roll", color = palette.signal) }
            },
            dismissButton = { TextButton(onClick = { addToRollTargetIds = null }) { Text("Cancel", color = palette.ink2) } },
        )
    }

    confirmDeleteIds?.let { ids ->
        AlertDialog(
            onDismissRequest = { confirmDeleteIds = null },
            containerColor = palette.rail,
            title = { Text("Delete ${ids.size} photograph(s)?", color = palette.ink) },
            text = { Text("Removes the local copy and edits from Film Computer. Originals in DCIM remain untouched.", color = palette.ink2) },
            confirmButton = {
                TextButton(onClick = {
                    vm.deleteFrames(ids)
                    confirmDeleteIds = null
                    selecting = false
                    selectedIds = emptySet()
                }) { Text("Delete", color = palette.danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDeleteIds = null }) { Text("Cancel", color = palette.ink2) } },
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
            containerColor = palette.rail,
            title = { Text("Software credits", color = palette.ink) },
            text = {
                Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
                    Text("Film Computer uses LibRaw 0.22.2 (CDDL-1.0 / LGPL-2.1).", fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = palette.ink)
                    Spacer(Modifier.height(8.dp))
                    Text(text, fontSize = 11.sp, fontFamily = FontFamily.Monospace, color = palette.ink2)
                }
            },
            confirmButton = { TextButton(onClick = { showCreditsDialog = false }) { Text("Close", color = palette.ink) } },
        )
    }
}

@Composable
fun RollDetailScreen(vm: AppViewModel, rollId: String) {
    val palette = LocalOpticalPalette.current
    val roll = vm.index.rolls.firstOrNull { it.id == rollId }
    if (roll == null) {
        LaunchedEffect(Unit) { vm.route = Route.Library }
        return
    }
    val catalog = vm.catalog ?: return
    val stock = catalog.stockById(roll.stockId)
    val stockName = stock?.name ?: roll.stockId
    val rebateMeta = remember(stock?.id, palette.mode) { stockRebateMeta(stock, palette) }
    var picksOnly by remember { mutableStateOf(false) }
    var showRename by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var selecting by remember { mutableStateOf(false) }
    val rollFrames = remember(roll.frames, vm.frames, picksOnly, vm.index.picks) {
        roll.frames.mapNotNull { vm.frameById(it) }
            .filter { !picksOnly || it.id in vm.index.picks }
    }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        vm.importUris(uris, targetRollId = roll.id, openIfSingle = false)
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.well)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Architectural Swiss rail header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 6.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { vm.route = Route.Library }) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = palette.ink)
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clickable { showRename = true },
                ) {
                    Text(
                        roll.name,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Medium,
                        letterSpacing = (-0.3).sp,
                        color = palette.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(width = 2.5.dp, height = 10.dp)
                                .clip(RoundedCornerShape(1.dp))
                                .background(rebateMeta.edgeColor),
                        )
                        Text(
                            "${stockName.uppercase()} · ${rebateMeta.chemistry} · ${roll.frames.size} FRAMES",
                            fontSize = 9.5.sp,
                            fontFamily = FontFamily.Monospace,
                            letterSpacing = 0.7.sp,
                            color = palette.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                OpticalModeToggleButton(compact = true)
                TextButton(
                    onClick = {
                        vm.setCameraActiveRoll(roll.id)
                        vm.updateCameraEdit { it.copy(index = catalog.indexOfStock(roll.stockId), paper = null) }
                        vm.openCamera()
                    },
                    contentPadding = PaddingValues(horizontal = 8.dp),
                ) {
                    Text("SHOOT", color = palette.signal, fontSize = 10.5.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
                }
                IconButton(onClick = { filePicker.launch(arrayOf("*/*")) }, modifier = Modifier.size(36.dp)) {
                    Icon(Icons.Default.Add, contentDescription = "Add", tint = palette.ink)
                }
            }
            HairlineDivider()

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(palette.rail)
                    .padding(horizontal = 16.dp),
            ) {
                PanelOption("All (${roll.frames.size})", !picksOnly, Modifier.weight(1f), isTab = true) { picksOnly = false }
                PanelOption("Picks", picksOnly, Modifier.weight(1f), isTab = true) { picksOnly = true }
            }

            // Calibrated darkroom contact sheet
            BoxWithConstraints(modifier = Modifier.fillMaxSize().background(palette.well)) {
                val cols = if (maxWidth >= 600.dp) 4 else 2
                LazyVerticalGrid(
                    columns = GridCells.Fixed(cols),
                    contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 14.dp, bottom = if (selecting) 92.dp else 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.fillMaxSize(),
                ) {
                    itemsIndexed(rollFrames, key = { _, f -> f.id }) { idx, frame ->
                        ContactProofCard(
                            frame = frame,
                            frameNumber = String.format(Locale.US, "%02dA", idx + 1),
                            vm = vm,
                            selected = frame.id in selectedIds,
                            selecting = selecting,
                            picked = frame.id in vm.index.picks,
                            darkSheet = true,
                            onClick = {
                                if (selecting) {
                                    selectedIds = if (frame.id in selectedIds) selectedIds - frame.id else selectedIds + frame.id
                                    if (selectedIds.isEmpty()) selecting = false
                                } else {
                                    vm.openDevelop(frame.id, rollFrames.map { it.id })
                                }
                            },
                            onLongClick = {
                                selecting = true
                                selectedIds = selectedIds + frame.id
                            },
                        )
                    }
                }
            }
        }

        if (selecting) {
            OpticalFloatingDock(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 18.dp),
            ) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color(0xFFF3F2EE))
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Text(
                        "${selectedIds.size} SEL",
                        fontSize = 9.5.sp,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.SemiBold,
                        color = Color(0xFF0A0A0C),
                    )
                }
                OpticalDockButton(label = "Develop") {
                    selectedIds.firstOrNull()?.let { first ->
                        vm.openDevelop(first, rollFrames.map { it.id })
                    }
                }
                OpticalDockDivider()
                OpticalDockButton(label = "Make Single") {
                    vm.makeSingles(selectedIds.toList())
                    selecting = false
                    selectedIds = emptySet()
                }
                OpticalDockButton(label = "Done") {
                    selecting = false
                    selectedIds = emptySet()
                }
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

/**
 * Architectural 3-frame contact cover triptych roll card with stock rebate pill & color edge rule.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RollTriptychCard(
    roll: FilmRoll,
    vm: AppViewModel,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    val stock = vm.catalog?.stockById(roll.stockId)
    val stockName = stock?.name ?: roll.stockId
    val meta = remember(stock?.id, palette.mode) { stockRebateMeta(stock, palette) }
    val coverFrames = remember(roll.frames, vm.frames) {
        roll.frames.take(3).mapNotNull { vm.frameById(it) }
    }
    coverFrames.forEach { f ->
        LaunchedEffect(f.id) { vm.ensureThumb(f) }
    }
    val bmp0 = coverFrames.getOrNull(0)?.let { vm.thumbs[it.id] }
    val bmp1 = coverFrames.getOrNull(1)?.let { vm.thumbs[it.id] }
    val bmp2 = coverFrames.getOrNull(2)?.let { vm.thumbs[it.id] }
    val pickCount = remember(roll.frames, vm.index.picks) {
        roll.frames.count { it in vm.index.picks }
    }
    val cardShape = RoundedCornerShape(10.dp)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(palette.rail)
            .border(1.dp, palette.line, cardShape)
            .combinedClickable(onClick = onClick, onLongClick = onLongClick),
    ) {
        // 3-frame contact cover triptych inside calibrated dark well
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(166.dp)
                .background(palette.well),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Box(
                modifier = Modifier
                    .weight(1.65f)
                    .fillMaxHeight()
                    .background(Color(0xFF111114)),
                contentAlignment = Alignment.Center,
            ) {
                if (bmp0 != null) {
                    Image(bmp0.asImageBitmap(), roll.name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                } else {
                    Text("NO FRAMES", fontSize = 9.sp, fontFamily = FontFamily.Monospace, color = Color(0x66F3F2EE))
                }
            }
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight(),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .background(Color(0xFF141418)),
                ) {
                    val side1 = bmp1 ?: bmp0
                    if (side1 != null) {
                        Image(side1.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    }
                }
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .background(Color(0xFF141418)),
                ) {
                    val side2 = bmp2 ?: bmp1
                    if (side2 != null) {
                        Image(side2.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                    }
                }
            }
        }

        // Roll metadata + archival stock rebate pill with colored stock edge rule
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = roll.name,
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = (-0.25).sp,
                    color = palette.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    text = "${roll.frames.size} FRAMES · $pickCount PICKS · ${meta.chemistry}",
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.8.sp,
                    color = palette.ink2,
                    maxLines = 1,
                )
            }
            Spacer(Modifier.width(10.dp))
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(6.dp))
                    .padding(horizontal = 9.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(width = 2.5.dp, height = 14.dp)
                        .clip(RoundedCornerShape(1.dp))
                        .background(meta.edgeColor),
                )
                Text(
                    text = stockName.uppercase(),
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Medium,
                    letterSpacing = 0.75.sp,
                    color = palette.ink,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * Clean numbered contact proof card with pick flag, stock tag, and dual-edge ProofOutline.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ContactProofCard(
    frame: Frame,
    frameNumber: String,
    vm: AppViewModel,
    selected: Boolean,
    selecting: Boolean,
    picked: Boolean,
    darkSheet: Boolean = false,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
) {
    val palette = LocalOpticalPalette.current
    LaunchedEffect(frame.id) { vm.ensureThumb(frame) }
    val bmp = vm.thumbs[frame.id]
    val catalog = vm.catalog
    val isRaw = catalog?.let { frame.isRaw(it) } == true
    val edit = vm.editFor(frame)
    val stockShort = remember(edit.index, catalog) {
        catalog?.stocks?.getOrNull(edit.index)?.name?.uppercase() ?: ""
    }
    val cardBg = if (darkSheet) Color(0xFF121215) else palette.rail
    val cardBorder = if (darkSheet) Color(0x1AFFFFFF) else palette.line
    val primaryInk = if (darkSheet) Color(0xFFF3F2EE) else palette.ink
    val secondaryInk = if (darkSheet) Color(0x99F3F2EE) else palette.ink2
    val shape = RoundedCornerShape(7.dp)

    Column(
        modifier = Modifier
            .clip(shape)
            .background(cardBg)
            .then(
                if (selected) Modifier.proofBorder(true)
                else Modifier.border(1.dp, cardBorder, shape),
            )
            .combinedClickable(onClick = onClick, onLongClick = onLongClick),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1.38f)
                .background(palette.well),
        ) {
            if (bmp != null) {
                Image(bmp.asImageBitmap(), frame.name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            }
            if (isRaw) {
                Text(
                    "RAW",
                    fontSize = 8.sp,
                    fontFamily = FontFamily.Monospace,
                    letterSpacing = 0.8.sp,
                    color = Color(0xFFF3F2EE),
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(6.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Color(0xC709090B))
                        .border(0.75.dp, Color(0x24FFFFFF), RoundedCornerShape(4.dp))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
            if (picked) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Color(0xB809090B))
                        .padding(3.dp),
                ) {
                    Icon(
                        Icons.Default.Flag,
                        contentDescription = "Pick",
                        tint = palette.wellSignal,
                        modifier = Modifier.size(11.dp),
                    )
                }
            }
            if (selecting) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(6.dp)
                        .size(17.dp)
                        .clip(CircleShape)
                        .background(if (selected) palette.wellSignal else Color(0x8809090B))
                        .border(1.2.dp, Color.White, CircleShape),
                )
            }
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 9.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = frameNumber,
                fontSize = 9.5.sp,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.SemiBold,
                color = primaryInk,
                maxLines = 1,
            )
            Spacer(Modifier.width(6.dp))
            Text(
                text = stockShort.ifBlank { frame.name },
                fontSize = 8.5.sp,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.5.sp,
                color = secondaryInk,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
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
    val palette = LocalOpticalPalette.current
    val hasRecovery = recoverableCount > 0
    val shape = RoundedCornerShape(7.dp)

    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text("Photographs & Rolls", fontSize = 23.sp, fontWeight = FontWeight.Normal, letterSpacing = (-0.6).sp, color = palette.ink)
        Spacer(Modifier.height(8.dp))
        Text(
            "Shoot a frame or import photographs to start an archival roll.",
            fontSize = 13.sp,
            color = palette.ink2,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(26.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(46.dp)
                .clip(shape)
                .background(palette.invBg)
                .clickable(onClick = onShoot)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("Open Spectral Camera", fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, color = palette.invInk)
        }
        Spacer(Modifier.height(8.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp)
                .clip(shape)
                .background(if (hasRecovery) palette.elev else palette.surface)
                .border(1.dp, if (hasRecovery) palette.signal.copy(alpha = 0.7f) else palette.lineStrong, shape)
                .clickable(onClick = onRestore)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Default.CloudDone, contentDescription = null, tint = if (hasRecovery) palette.signal else palette.ink2, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                if (hasRecovery) "Restore $recoverableCount previous photo(s)" else "Restore from Film Computer folder",
                color = palette.ink,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
            )
        }
        Spacer(Modifier.height(8.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp)
                .clip(shape)
                .background(palette.surface)
                .border(1.dp, palette.line, shape)
                .clickable(onClick = onImportFiles)
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("Import RAW / TIFF from Files", color = palette.ink2, fontSize = 13.sp)
        }
        Spacer(Modifier.height(4.dp))
        TextButton(onClick = onImportPhotos) {
            Text("Import from Photos", color = palette.ink3, fontSize = 12.5.sp)
        }
    }
}

@Composable
private fun NewRollDialog(vm: AppViewModel, onDismiss: () -> Unit, onCreate: (String, String) -> Unit) {
    val palette = LocalOpticalPalette.current
    val catalog = vm.catalog ?: return
    var name by remember { mutableStateOf(vm.index.nextRollName()) }
    var stockId by remember { mutableStateOf("negative") }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                OpticalSectionHeader("01", "New archival roll", "ASSIGN EMULSION")
                Text("New roll", color = palette.ink, fontSize = 18.sp, fontWeight = FontWeight.Medium)
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Roll name") },
                    singleLine = true,
                    colors = opticalTextFieldColors(),
                    modifier = Modifier.fillMaxWidth(),
                )
                SectionCaption("Starting emulsion")
                Column(
                    modifier = Modifier.height(230.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    @Composable
                    fun RollStockOption(s: studio.filmcomputer.android.core.Stock) {
                        val active = s.id == stockId
                        val rowShape = RoundedCornerShape(7.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(rowShape)
                                .background(if (active) palette.elev else palette.surface)
                                .border(if (active) 1.2.dp else 1.dp, if (active) palette.invBg else palette.line, rowShape)
                                .clickable { stockId = s.id }
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(9.dp),
                        ) {
                            ArchivalRebateBadge(stock = s, compact = true, highlighted = active)
                            Text(
                                s.name,
                                fontSize = 13.sp,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                color = palette.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            if (active) Box(Modifier.size(6.dp).clip(CircleShape).background(palette.signal))
                        }
                    }
                    catalog.groupedStocks().forEach { (title, entries) ->
                        if (title == "Under Review") {
                            SectionCaption("$title (${entries.size})", Modifier.padding(top = 6.dp, bottom = 2.dp))
                            catalog.underReviewSubgroups().forEach { (cat, sub) ->
                                Text(
                                    "${cat.title.uppercase()} (${sub.size})",
                                    fontSize = 8.5.sp,
                                    fontFamily = FontFamily.Monospace,
                                    color = palette.ink3,
                                    modifier = Modifier.padding(top = 4.dp, bottom = 2.dp),
                                )
                                sub.forEach { (_, s) -> RollStockOption(s) }
                            }
                        } else {
                            SectionCaption(title, Modifier.padding(top = 6.dp, bottom = 2.dp))
                            entries.forEach { (_, s) -> RollStockOption(s) }
                        }
                    }
                }
            }
        },
        confirmButton = {
            Button(
                onClick = { onCreate(name, stockId) },
                colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                shape = RoundedCornerShape(7.dp),
            ) { Text("Create", fontWeight = FontWeight.SemiBold) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel", color = palette.ink2) } },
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
    val palette = LocalOpticalPalette.current
    val linked = vm.linkedFolderPath
    val linkedDocs = vm.linkedDocsPath
    val shape = RoundedCornerShape(7.dp)
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                OpticalSectionHeader("01", "Archival storage", "SIDECARS & SYNC")
                Text("Storage & Edit Backup", color = palette.ink, fontSize = 18.sp, fontWeight = FontWeight.Medium)
            }
        },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SectionCaption("RAW Edit Sidecars (.film.json)")
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(palette.surface)
                        .border(1.dp, if (linked != null) palette.signal else palette.line, shape)
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        if (linked != null) "Side-by-side linked: $linked"
                        else "Automatic mirror: ${FilmStoragePaths.DOCS_ROOT}",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (linked != null) palette.signal else palette.ink,
                    )
                    Text(
                        if (linked != null) {
                            "Every RAW edit writes .film.json beside its DNG in Camera/RAW/ and Roll/, plus Library/index.json & virtual_stocks.json. Copy this one folder to back up everything."
                        } else {
                            "Live edits auto-mirror to ${FilmStoragePaths.DOCS_ROOT} and Google Cloud Backup. Link ${FilmStoragePaths.ROOT} below to keep .film.json literally side-by-side next to every RAW."
                        },
                        fontSize = 11.sp,
                        color = palette.ink2,
                    )
                }

                Button(
                    onClick = { onDismiss(); onLinkFolder() },
                    colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                    shape = shape,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        if (linked != null) "Change linked folder" else "Link Pictures/Film Computer/",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OpticalPill(
                        text = "Restore photos",
                        active = false,
                        onClick = { onDismiss(); onRestorePhotos() },
                        modifier = Modifier.weight(1f).height(36.dp),
                    )
                    if (linked != null) {
                        OpticalPill(
                            text = "Unlink",
                            active = false,
                            onClick = { vm.unlinkBackupFolder() },
                            modifier = Modifier.weight(1f).height(36.dp),
                        )
                    }
                }

                OpticalPill(
                    text = if (linkedDocs != null) "Re-apply .film.json edits ($linkedDocs)"
                    else "Recover .film.json edits from Documents",
                    active = false,
                    onClick = {
                        onDismiss()
                        if (linkedDocs != null) vm.recoverSidecarsFromBackup()
                        else onRecoverDocsEdits()
                    },
                    modifier = Modifier.fillMaxWidth().height(36.dp),
                )

                OpticalPill(
                    text = "Sync all RAWs & edits now",
                    active = false,
                    onClick = { vm.syncLibraryRawsToExternal(); onDismiss() },
                    modifier = Modifier.fillMaxWidth().height(36.dp),
                )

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
                    color = palette.ink3,
                )
            }
        },
        confirmButton = {
            Button(
                onClick = onDismiss,
                colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                shape = shape,
            ) { Text("Done", fontWeight = FontWeight.SemiBold) }
        },
    )
}

@Composable
private fun RenameRollDialog(initial: String, onDismiss: () -> Unit, onRename: (String) -> Unit) {
    val palette = LocalOpticalPalette.current
    var name by remember { mutableStateOf(initial) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = palette.rail,
        title = { Text("Rename roll", color = palette.ink) },
        text = {
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                singleLine = true,
                colors = opticalTextFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            Button(
                onClick = { onRename(name) },
                colors = ButtonDefaults.buttonColors(containerColor = palette.invBg, contentColor = palette.invInk),
                shape = RoundedCornerShape(7.dp),
            ) { Text("Save", fontWeight = FontWeight.SemiBold) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel", color = palette.ink2) } },
    )
}
