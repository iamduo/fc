package studio.filmcomputer.android.core

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.util.Locale

data class RestorableMediaEntry(
    val uri: Uri,
    val displayName: String,
)

/**
 * Keeps portable `.film.json` edit sidecars and library metadata (`index.json`, `virtual_stocks.json`)
 * backed up outside private app storage:
 *
 * 1. If the user links a folder via Android's Storage Access Framework (SAF) — typically
 *    `Pictures/Film Computer/` — `.film.json` sidecars are written literally side-by-side next to
 *    each RAW in `Camera/RAW/` and `Roll/`, with `Library/{index,virtual_stocks}.json` in the same tree.
 * 2. Even before any folder is linked (zero prompts), live `.film.json` edits and library metadata
 *    are automatically mirrored in place to `Documents/Film Computer/` via `MediaStore.Files`.
 */
class EditBackupManager(private val context: Context) {
    private val tag = "EditBackupManager"
    private val prefs = context.getSharedPreferences("fc_prefs", Context.MODE_PRIVATE)
    private val keyLinkedTree = "fc_linked_tree_uri"
    private val keyLinkedDocsTree = "fc_linked_docs_tree_uri"

    fun linkedTreeUri(): Uri? = readPersistedTreeUri(keyLinkedTree)

    fun linkedDocsTreeUri(): Uri? = readPersistedTreeUri(keyLinkedDocsTree)

    private fun readPersistedTreeUri(key: String): Uri? {
        val raw = prefs.getString(key, null) ?: return null
        val uri = runCatching { Uri.parse(raw) }.getOrNull() ?: return null
        val persisted = context.contentResolver.persistedUriPermissions
        val hasAccess = persisted.any { it.uri == uri && it.isReadPermission && it.isWritePermission }
        if (!hasAccess) {
            prefs.edit().remove(key).apply()
            return null
        }
        return uri
    }

    fun linkedFolderDisplayName(): String? = treeDisplayName(linkedTreeUri())

    fun linkedDocsDisplayName(): String? = treeDisplayName(linkedDocsTreeUri())

    private fun treeDisplayName(uri: Uri?): String? {
        if (uri == null) return null
        val docId = runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrNull() ?: return uri.lastPathSegment
        return docId.removePrefix("primary:").ifBlank { docId }
    }

    fun initialPickerUri(): Uri =
        DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            "primary:${FilmStoragePaths.ROOT}",
        )

    fun initialDocumentsPickerUri(): Uri =
        DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            "primary:${FilmStoragePaths.DOCS_ROOT}",
        )

    fun linkTree(uri: Uri): Boolean = persistTreeUri(keyLinkedTree, uri)

    fun linkDocumentsTree(uri: Uri): Boolean = persistTreeUri(keyLinkedDocsTree, uri)

    private fun persistTreeUri(key: String, uri: Uri): Boolean {
        return runCatching {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            context.contentResolver.takePersistableUriPermission(uri, flags)
            prefs.edit().putString(key, uri.toString()).apply()
            true
        }.getOrElse {
            Log.w(tag, "Failed to persist SAF tree URI $uri", it)
            false
        }
    }

    fun unlinkTree() = releaseTreeUri(keyLinkedTree)

    fun unlinkDocumentsTree() = releaseTreeUri(keyLinkedDocsTree)

    private fun releaseTreeUri(key: String) {
        val prev = prefs.getString(key, null)?.let { runCatching { Uri.parse(it) }.getOrNull() }
        prefs.edit().remove(key).apply()
        if (prev != null) {
            runCatching {
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                context.contentResolver.releasePersistableUriPermission(prev, flags)
            }
        }
    }

    fun isCameraShot(frame: Frame): Boolean =
        frame.name.startsWith("FC_") && frame.extension.equals("dng", ignoreCase = true)

    fun sidecarSubdirsFor(frame: Frame): List<String> =
        if (isCameraShot(frame)) listOf("Camera", "RAW") else listOf("Roll")

    private fun adjustedWriteSubdirs(treeUri: Uri, canonical: List<String>): List<String> {
        val docId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: return canonical
        val lower = docId.lowercase(Locale.US).trimEnd('/')
        return when (canonical) {
            listOf("Camera", "RAW") -> when {
                lower.endsWith("/camera/raw") -> emptyList()
                lower.endsWith("/camera") -> listOf("RAW")
                else -> canonical
            }
            listOf("Roll") -> if (lower.endsWith("/roll")) emptyList() else canonical
            listOf("Library") -> if (lower.endsWith("/library")) emptyList() else canonical
            listOf("Exports") -> if (lower.endsWith("/exports")) emptyList() else canonical
            else -> canonical
        }
    }

    private fun candidateReadSubdirs(preferCameraRaw: Boolean): List<List<String>> = if (preferCameraRaw) {
        listOf(listOf("Camera", "RAW"), listOf("RAW"), listOf("Roll"), emptyList())
    } else {
        listOf(listOf("Roll"), listOf("Camera", "RAW"), listOf("RAW"), emptyList())
    }

    fun writeFrameSidecar(frame: Frame, recipeJson: String): Boolean {
        val fileName = "${frame.name}.film.json"
        val canonical = sidecarSubdirsFor(frame)
        val tree = linkedTreeUri()
        if (tree != null) {
            if (writeTextInTree(tree, adjustedWriteSubdirs(tree, canonical), fileName, recipeJson)) return true
        }
        val docsTree = linkedDocsTreeUri()
        if (docsTree != null) {
            if (writeTextInTree(docsTree, adjustedWriteSubdirs(docsTree, canonical), fileName, recipeJson)) return true
        }
        val docsPath = if (isCameraShot(frame)) FilmStoragePaths.DOCS_CAMERA_RAW else FilmStoragePaths.DOCS_ROLL
        return writeTextToDocuments(docsPath, fileName, recipeJson)
    }

    fun writeFrameSidecarToLinkedMediaTree(frame: Frame, recipeJson: String): Boolean {
        val tree = linkedTreeUri() ?: return false
        val fileName = "${frame.name}.film.json"
        val subdirs = adjustedWriteSubdirs(tree, sidecarSubdirsFor(frame))
        return writeTextInTree(tree, subdirs, fileName, recipeJson)
    }

    fun writeLibraryMetadata(indexJson: String, virtualStocksJson: String): Boolean {
        val tree = linkedTreeUri()
        if (tree != null) {
            val sub = adjustedWriteSubdirs(tree, listOf("Library"))
            val a = writeTextInTree(tree, sub, "index.json", indexJson)
            val b = writeTextInTree(tree, sub, "virtual_stocks.json", virtualStocksJson)
            if (a && b) return true
        }
        val docsTree = linkedDocsTreeUri()
        if (docsTree != null) {
            val sub = adjustedWriteSubdirs(docsTree, listOf("Library"))
            val a = writeTextInTree(docsTree, sub, "index.json", indexJson)
            val b = writeTextInTree(docsTree, sub, "virtual_stocks.json", virtualStocksJson)
            if (a && b) return true
        }
        val a = writeTextToDocuments(FilmStoragePaths.DOCS_LIBRARY, "index.json", indexJson)
        val b = writeTextToDocuments(FilmStoragePaths.DOCS_LIBRARY, "virtual_stocks.json", virtualStocksJson)
        return a && b
    }

    /** Writes an optional export `.film.json` sidecar and returns the user-facing destination path. */
    fun writeExportSidecar(fileName: String, recipeJson: String): String {
        val tree = linkedTreeUri()
        if (tree != null && writeTextInTree(tree, adjustedWriteSubdirs(tree, listOf("Exports")), fileName, recipeJson)) {
            val root = linkedFolderDisplayName() ?: FilmStoragePaths.ROOT
            return "$root/Exports"
        }
        val docsTree = linkedDocsTreeUri()
        if (docsTree != null && writeTextInTree(docsTree, adjustedWriteSubdirs(docsTree, listOf("Exports")), fileName, recipeJson)) {
            val root = linkedDocsDisplayName() ?: FilmStoragePaths.DOCS_ROOT
            return "$root/Exports"
        }
        writeTextToDocuments(FilmStoragePaths.DOCS_EXPORTS, fileName, recipeJson)
        return FilmStoragePaths.DOCS_EXPORTS
    }

    /** Copies a source media file into the linked SAF folder if not already present there. */
    fun ensureMediaInLinkedTree(frame: Frame, sourceFile: File, mimeType: String): Boolean {
        val tree = linkedTreeUri() ?: return false
        val subdirs = adjustedWriteSubdirs(tree, sidecarSubdirsFor(frame))
        val fileName = "${frame.name}.${frame.extension}"
        return runCatching {
            val dirUri = resolveSubdir(tree, subdirs, createMissing = true) ?: return false
            if (findChild(tree, dirUri, fileName) != null) return true
            val created = DocumentsContract.createDocument(context.contentResolver, dirUri, mimeType, fileName)
                ?: return false
            context.contentResolver.openOutputStream(created, "w")?.use { out ->
                FileInputStream(sourceFile).use { input -> input.copyTo(out, 256 * 1024) }
            }
            true
        }.getOrElse {
            Log.w(tag, "Failed archiving $fileName into linked tree", it)
            false
        }
    }

    /** Looks up an external original file inside the linked SAF folder (used if a MediaStore URI changes). */
    fun findMediaUriInLinkedTree(frame: Frame): Uri? {
        val tree = linkedTreeUri() ?: return null
        val fileName = frame.externalDisplayName
        for (sub in candidateReadSubdirs(isCameraShot(frame))) {
            val dirUri = resolveSubdir(tree, sub, createMissing = false) ?: continue
            findChild(tree, dirUri, fileName, wantDir = false)?.let { return it }
        }
        return null
    }

    /** Looks for a matching `<stem>.film.json` sidecar in linked SAF folders or `Documents/Film Computer/`. */
    fun findSidecarJson(stem: String, preferCameraRaw: Boolean): String? {
        val fileName = "$stem.film.json"
        val subdirsOrder = candidateReadSubdirs(preferCameraRaw)
        for (tree in listOfNotNull(linkedTreeUri(), linkedDocsTreeUri())) {
            for (sub in subdirsOrder) {
                readTextInTree(tree, sub, fileName)?.let { return it }
            }
        }
        val docsOrder = if (preferCameraRaw) {
            listOf(FilmStoragePaths.DOCS_CAMERA_RAW, FilmStoragePaths.DOCS_ROLL)
        } else {
            listOf(FilmStoragePaths.DOCS_ROLL, FilmStoragePaths.DOCS_CAMERA_RAW)
        }
        for (dir in docsOrder) {
            readTextFromDocuments(dir, fileName)?.let { return it }
        }
        return null
    }

    fun readLibraryMetadata(): Pair<String?, String?> {
        for (tree in listOfNotNull(linkedTreeUri(), linkedDocsTreeUri())) {
            for (sub in listOf(listOf("Library"), emptyList())) {
                val idx = readTextInTree(tree, sub, "index.json")
                val vs = readTextInTree(tree, sub, "virtual_stocks.json")
                if (idx != null || vs != null) return idx to vs
            }
        }
        val idx = readTextFromDocuments(FilmStoragePaths.DOCS_LIBRARY, "index.json")
        val vs = readTextFromDocuments(FilmStoragePaths.DOCS_LIBRARY, "virtual_stocks.json")
        return idx to vs
    }

    /** Lists restorable image/RAW entries in `<linked>/Camera/RAW` and `<linked>/Roll` (with direct-folder fallback). */
    fun listRestorableMediaEntries(): List<RestorableMediaEntry> {
        val tree = linkedTreeUri() ?: return emptyList()
        val out = mutableListOf<RestorableMediaEntry>()
        val seen = mutableSetOf<String>()
        fun addAll(entries: List<RestorableMediaEntry>) {
            for (e in entries) {
                if (seen.add(e.displayName.lowercase(Locale.US))) out += e
            }
        }
        addAll(listMediaInTree(tree, listOf("Camera", "RAW")))
        addAll(listMediaInTree(tree, listOf("Roll")))
        if (out.isEmpty()) {
            addAll(listMediaInTree(tree, listOf("RAW")))
            addAll(listMediaInTree(tree, emptyList()))
        }
        return out
    }

    /** Lists restorable image/RAW URIs in `<linked>/Camera/RAW` and `<linked>/Roll`. */
    fun listRestorableMediaUris(): List<Uri> = listRestorableMediaEntries().map { it.uri }

    // ---- SAF (DocumentsContract) helpers ----

    private fun resolveSubdir(treeUri: Uri, segments: List<String>, createMissing: Boolean): Uri? {
        var currentDocId = DocumentsContract.getTreeDocumentId(treeUri)
        var currentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, currentDocId)
        for (seg in segments) {
            val existing = findChild(treeUri, currentUri, seg, wantDir = true)
            if (existing != null) {
                currentUri = existing
            } else if (createMissing) {
                val created = DocumentsContract.createDocument(
                    context.contentResolver,
                    currentUri,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    seg,
                ) ?: return null
                currentUri = created
            } else {
                return null
            }
        }
        return currentUri
    }

    private fun findChild(treeUri: Uri, parentUri: Uri, name: String, wantDir: Boolean? = null): Uri? {
        val parentDocId = DocumentsContract.getDocumentId(parentUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        return runCatching {
            context.contentResolver.query(childrenUri, projection, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val docId = c.getString(0) ?: continue
                    val display = c.getString(1) ?: continue
                    val mime = c.getString(2) ?: ""
                    val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
                    if (wantDir != null && isDir != wantDir) continue
                    if (display.equals(name, ignoreCase = true)) {
                        return@use DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                    }
                }
                null
            }
        }.getOrNull()
    }

    private fun writeTextInTree(treeUri: Uri, subdirs: List<String>, fileName: String, content: String): Boolean {
        return runCatching {
            val dirUri = resolveSubdir(treeUri, subdirs, createMissing = true) ?: return false
            val targetUri = findChild(treeUri, dirUri, fileName, wantDir = false)
                ?: DocumentsContract.createDocument(context.contentResolver, dirUri, "application/json", fileName)
                ?: return false
            context.contentResolver.openOutputStream(targetUri, "wt")?.use { out ->
                out.write(content.toByteArray(Charsets.UTF_8))
                out.flush()
            } ?: return false
            true
        }.getOrElse {
            Log.w(tag, "SAF write failed for $subdirs/$fileName", it)
            false
        }
    }

    private fun readTextInTree(treeUri: Uri, subdirs: List<String>, fileName: String): String? {
        return runCatching {
            val dirUri = resolveSubdir(treeUri, subdirs, createMissing = false) ?: return null
            val targetUri = findChild(treeUri, dirUri, fileName, wantDir = false) ?: return null
            context.contentResolver.openInputStream(targetUri)?.use { it.readBytes().toString(Charsets.UTF_8) }
        }.getOrNull()
    }

    private fun listMediaInTree(treeUri: Uri, subdirs: List<String>): List<RestorableMediaEntry> {
        val dirUri = resolveSubdir(treeUri, subdirs, createMissing = false) ?: return emptyList()
        val parentDocId = DocumentsContract.getDocumentId(dirUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        val result = mutableListOf<RestorableMediaEntry>()
        runCatching {
            context.contentResolver.query(childrenUri, projection, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val docId = c.getString(0) ?: continue
                    val name = c.getString(1) ?: continue
                    val mime = c.getString(2) ?: ""
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                    if (name.startsWith(".") || name.endsWith(".json", ignoreCase = true)) continue
                    result += RestorableMediaEntry(
                        uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId),
                        displayName = name,
                    )
                }
            }
        }
        return result
    }

    // ---- MediaStore.Files (Documents/Film Computer/) fallback helpers ----

    private fun writeTextToDocuments(relativeSubdir: String, fileName: String, content: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val cr = context.contentResolver
        val collection = MediaStore.Files.getContentUri("external")

        // Try updating an existing file owned by this app in place (prevents "(1)" duplicates)
        val existingUri = findMediaStoreFile(relativeSubdir, fileName)
        if (existingUri != null) {
            val updated = runCatching {
                cr.openOutputStream(existingUri, "wt")?.use { out ->
                    out.write(content.toByteArray(Charsets.UTF_8))
                    out.flush()
                } != null
            }.getOrDefault(false)
            if (updated) return true
        }

        return runCatching {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/json")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativeSubdir)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = cr.insert(collection, values) ?: return false
            try {
                cr.openOutputStream(uri, "w")?.use { out ->
                    out.write(content.toByteArray(Charsets.UTF_8))
                    out.flush()
                } ?: throw IllegalStateException("Could not open stream")
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                cr.update(uri, done, null, null)
                true
            } catch (e: Exception) {
                cr.delete(uri, null, null)
                throw e
            }
        }.getOrElse {
            Log.w(tag, "Documents write failed for $relativeSubdir/$fileName", it)
            false
        }
    }

    private fun readTextFromDocuments(relativeSubdir: String, fileName: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val uri = findMediaStoreFile(relativeSubdir, fileName) ?: return null
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) }
        }.getOrNull()
    }

    private fun findMediaStoreFile(relativeSubdir: String, fileName: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val collection = MediaStore.Files.getContentUri("external")
        val normalized = if (relativeSubdir.endsWith("/")) relativeSubdir else "$relativeSubdir/"
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND (${MediaStore.MediaColumns.RELATIVE_PATH} = ? OR ${MediaStore.MediaColumns.RELATIVE_PATH} = ?)"
        val args = arrayOf(fileName, normalized, relativeSubdir.trimEnd('/'))
        return runCatching {
            context.contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                selection,
                args,
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
            )?.use { c ->
                if (c.moveToFirst()) ContentUris.withAppendedId(collection, c.getLong(0)) else null
            }
        }.getOrNull()
    }
}
