package dev.voidspace.tubevault

import android.content.ContentUris
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.File
import java.io.FileOutputStream

/**
 * Native Android audio discovery helper:
 * 1. Recursively walks ANY nested folder tree selected via SAF (`ACTION_OPEN_DOCUMENT_TREE`).
 * 2. Scans the entire phone music library via `MediaStore.Audio.Media` (after `READ_MEDIA_AUDIO`).
 * 3. Materializes `content://` URIs into a temporary cache file on-demand for streaming upload.
 */
object AndroidMediaScanner {
    private val audioExtensions = setOf(
        "mp3", "m4a", "flac", "ogg", "wma",
        "wav", "aiff", "aif", "aac", "amr", "opus", "3gp", "mka", "caf",
    )

    fun isSupportedOrConvertible(name: String): Boolean {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || dot == name.length - 1) return false
        return audioExtensions.contains(name.substring(dot + 1).lowercase())
    }

    /**
     * Recursively lists all audio files under a SAF tree URI across unlimited subfolder levels.
     */
    fun scanDocumentTree(context: Context, treeUri: Uri): List<Map<String, Any>> {
        val results = mutableListOf<Map<String, Any>>()
        val rootDocId = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (_: Exception) {
            return results
        }
        val stack = ArrayDeque<Pair<String, String>>() // (docId, relativeFolder)
        stack.addLast(rootDocId to "")

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
        )

        while (stack.isNotEmpty()) {
            val (parentDocId, relFolder) = stack.removeLast()
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
            var cursor: Cursor? = null
            try {
                cursor = context.contentResolver.query(childrenUri, projection, null, null, null)
                if (cursor == null) continue
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)

                while (cursor.moveToNext()) {
                    val docId = if (idIdx >= 0) cursor.getString(idIdx) ?: continue else continue
                    val name = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) ?: "" else ""
                    val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx).coerceAtLeast(0L) else 0L

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        val nextFolder = if (relFolder.isEmpty()) name else "$relFolder/$name"
                        stack.addLast(docId to nextFolder)
                    } else if (mime.startsWith("audio/") || isSupportedOrConvertible(name)) {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        results.add(
                            mapOf(
                                "uri" to docUri.toString(),
                                "fileName" to name,
                                "sizeBytes" to size,
                                "relativeFolder" to relFolder,
                                "title" to "",
                                "artist" to "",
                                "album" to "",
                            ),
                        )
                    }
                }
            } catch (_: Exception) {
                // Skip unreadable subfolder and continue scanning the rest.
            } finally {
                cursor?.close()
            }
        }

        return results
    }

    /**
     * Scans all audio tracks indexed by Android's MediaStore across every folder.
     */
    fun scanMediaStore(context: Context): List<Map<String, Any>> {
        val results = mutableListOf<Map<String, Any>>()
        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }

        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.RELATIVE_PATH,
            @Suppress("DEPRECATION")
            MediaStore.Audio.Media.DATA,
        )

        val selection = "${MediaStore.Audio.Media.IS_RINGTONE} = 0 AND " +
            "${MediaStore.Audio.Media.IS_NOTIFICATION} = 0 AND " +
            "${MediaStore.Audio.Media.IS_ALARM} = 0"

        var cursor: Cursor? = null
        try {
            cursor = context.contentResolver.query(
                collection,
                projection,
                selection,
                null,
                "${MediaStore.Audio.Media.DISPLAY_NAME} COLLATE NOCASE ASC",
            )
            if (cursor == null) return results

            val idIdx = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val nameIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
            val titleIdx = cursor.getColumnIndex(MediaStore.Audio.Media.TITLE)
            val artistIdx = cursor.getColumnIndex(MediaStore.Audio.Media.ARTIST)
            val albumIdx = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM)
            val sizeIdx = cursor.getColumnIndex(MediaStore.Audio.Media.SIZE)
            val durIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DURATION)
            val relIdx = cursor.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
            @Suppress("DEPRECATION")
            val dataIdx = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)

            while (cursor.moveToNext()) {
                val id = cursor.getLong(idIdx)
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                if (name.isEmpty() || !isSupportedOrConvertible(name)) continue
                val title = if (titleIdx >= 0) cursor.getString(titleIdx) ?: "" else ""
                val artistRaw = if (artistIdx >= 0) cursor.getString(artistIdx) ?: "" else ""
                val artist = if (artistRaw == "<unknown>") "" else artistRaw
                val albumRaw = if (albumIdx >= 0) cursor.getString(albumIdx) ?: "" else ""
                val album = if (albumRaw == "<unknown>") "" else albumRaw
                val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx).coerceAtLeast(0L) else 0L
                val durationMs = if (durIdx >= 0) cursor.getLong(durIdx).coerceAtLeast(0L) else 0L
                val rel = if (relIdx >= 0) cursor.getString(relIdx) ?: "" else ""
                val filePath = if (dataIdx >= 0) cursor.getString(dataIdx) ?: "" else ""
                val uri = ContentUris.withAppendedId(collection, id)

                results.add(
                    mapOf(
                        "uri" to uri.toString(),
                        "fileName" to name,
                        "sizeBytes" to size,
                        "durationMs" to durationMs,
                        "relativeFolder" to rel.trimEnd('/'),
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "filePath" to filePath,
                    ),
                )
            }
        } finally {
            cursor?.close()
        }

        return results
    }

    /** Copies a `content://` URI to a temporary cache file preserving the exact clean filename. */
    fun copyUriToTempFile(context: Context, uriString: String, fileName: String): String {
        val uri = Uri.parse(uriString)
        val rawSafe = fileName.replace(Regex("[<>:\"/\\\\|?*]"), "_")
        val safeName = if (rawSafe.isBlank() || rawSafe == "." || rawSafe == "..") "audio_tmp" else rawSafe
        // Use a unique subfolder instead of prefixing the filename so YouTube Music
        // never shows a timestamp prefix when an untagged song falls back to filename.
        val tmpDir = File(context.cacheDir, "saf_stage/${System.nanoTime()}")
        tmpDir.mkdirs()
        val dest = File(tmpDir, safeName)
        context.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(dest).use { output ->
                input.copyTo(output, bufferSize = 256 * 1024)
            }
        } ?: throw IllegalStateException("Cannot open URI: $uriString")
        return dest.absolutePath
    }

    /** Hardware-accelerated ARMv8 SHA-256 via BoringSSL/OpenSSL MessageDigest (20-40x faster than Dart). */
    fun sha256File(filePath: String): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(256 * 1024)
        java.io.FileInputStream(filePath).use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
        }
        val bytes = digest.digest()
        val hex = CharArray(bytes.size * 2)
        val digits = "0123456789abcdef"
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            hex[i * 2] = digits[v ushr 4]
            hex[i * 2 + 1] = digits[v and 0x0F]
        }
        return String(hex)
    }
}
