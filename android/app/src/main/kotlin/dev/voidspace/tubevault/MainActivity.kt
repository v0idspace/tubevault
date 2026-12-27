package dev.voidspace.tubevault

import android.Manifest
import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.WindowManager
import android.webkit.CookieManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val converterChannel = "dev.voidspace.tubevault/audio_converter"
    private val cookieChannel = "dev.voidspace.tubevault/cookies"
    private val mediaChannel = "dev.voidspace.tubevault/media_scanner"
    private val wakelockChannel = "dev.voidspace.tubevault/wakelock"
    private val archiveChannel = "dev.voidspace.tubevault/archive"

    private val loginRequestCode = 9421
    private val folderPickerRequestCode = 9422
    private val mediaPermRequestCode = 9423
    private val archiveWriteConsentCode = 9424

    private var pendingLoginResult: MethodChannel.Result? = null
    private var pendingFolderResult: MethodChannel.Result? = null
    private var pendingMediaPermResult: MethodChannel.Result? = null
    private var pendingArchiveResult: MethodChannel.Result? = null
    private var pendingArchiveSourcePath: String? = null
    private var pendingArchiveTargetUri: Uri? = null

    private val ioExecutor = Executors.newFixedThreadPool(6)
    private val convertExecutor = Executors.newFixedThreadPool(4)
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, wakelockChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enable" -> {
                        runOnUiThread {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                    "disable" -> {
                        runOnUiThread {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cookieChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchYtmLogin" -> {
                        if (pendingLoginResult != null) {
                            result.error("BUSY", "Login window is already open.", null)
                            return@setMethodCallHandler
                        }
                        pendingLoginResult = result
                        val intent = Intent(this, YtmLoginActivity::class.java).apply {
                            putExtra("clear_cookies", call.argument<Boolean>("clearCookies") ?: true)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, loginRequestCode)
                    }
                    "clearCookies" -> {
                        CookieManager.getInstance().removeAllCookies {
                            CookieManager.getInstance().flush()
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickAndScanFolder" -> {
                        if (pendingFolderResult != null) {
                            result.error("BUSY", "Folder picker is already open.", null)
                            return@setMethodCallHandler
                        }
                        pendingFolderResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, folderPickerRequestCode)
                    }
                    "scanMediaLibrary" -> {
                        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            Manifest.permission.READ_MEDIA_AUDIO
                        } else {
                            Manifest.permission.READ_EXTERNAL_STORAGE
                        }
                        if (ContextCompat.checkSelfPermission(this, perm) != PackageManager.PERMISSION_GRANTED) {
                            if (pendingMediaPermResult != null) {
                                result.error("BUSY", "Permission request already in progress.", null)
                                return@setMethodCallHandler
                            }
                            pendingMediaPermResult = result
                            ActivityCompat.requestPermissions(this, arrayOf(perm), mediaPermRequestCode)
                            return@setMethodCallHandler
                        }
                        runMediaStoreScan(result)
                    }
                    "copyUriToTemp" -> {
                        val uriStr = call.argument<String>("uri")
                        val fileName = call.argument<String>("fileName") ?: "audio"
                        if (uriStr.isNullOrBlank()) {
                            result.error("BAD_ARGS", "uri is required", null)
                            return@setMethodCallHandler
                        }
                        ioExecutor.execute {
                            try {
                                val path = AndroidMediaScanner.copyUriToTempFile(this, uriStr, fileName)
                                mainHandler.post { result.success(path) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("COPY_FAILED", e.message ?: e.toString(), null) }
                            }
                        }
                    }
                    "sha256File" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("BAD_ARGS", "path is required", null)
                            return@setMethodCallHandler
                        }
                        ioExecutor.execute {
                            try {
                                val hash = AndroidMediaScanner.sha256File(path)
                                mainHandler.post { result.success(hash) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("HASH_FAILED", e.message ?: e.toString(), null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, converterChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(true)
                    "convertToM4a" -> {
                        val inputPath = call.argument<String>("inputPath")
                        val outputPath = call.argument<String>("outputPath")
                        val bitrateBps = call.argument<Int>("bitrateBps") ?: 320_000
                        if (inputPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                            result.error("BAD_ARGS", "inputPath and outputPath are required", null)
                            return@setMethodCallHandler
                        }
                        convertExecutor.execute {
                            try {
                                val out = AudioConverter.convertToM4a(inputPath, outputPath, bitrateBps)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("CONVERT_FAILED", e.message ?: e.toString(), null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, archiveChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "writeDownloadsArchive" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val fileName = call.argument<String>("fileName") ?: "tubevault-archive.tvault.zip"
                        if (sourcePath.isNullOrBlank()) {
                            result.error("BAD_ARGS", "sourcePath is required", null)
                            return@setMethodCallHandler
                        }
                        ioExecutor.execute { writeDownloadsArchive(sourcePath, fileName, result) }
                    }
                    "getDownloadsArchiveInfo" -> {
                        val fileName = call.argument<String>("fileName") ?: "tubevault-archive.tvault.zip"
                        ioExecutor.execute {
                            try {
                                mainHandler.post { result.success(queryDownloadsArchiveInfo(fileName)) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("INFO_FAILED", e.message ?: e.toString(), null) }
                            }
                        }
                    }
                    "shareFile" -> {
                        val pathOrUri = call.argument<String>("pathOrUri")
                        val mimeType = call.argument<String>("mimeType") ?: "application/zip"
                        if (pathOrUri.isNullOrBlank()) {
                            result.error("BAD_ARGS", "pathOrUri is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val shareUri = if (pathOrUri.startsWith("content://")) {
                                Uri.parse(pathOrUri)
                            } else {
                                FileProvider.getUriForFile(
                                    this,
                                    "$packageName.fileprovider",
                                    File(pathOrUri),
                                )
                            }
                            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, shareUri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(shareIntent, "Share TubeVault Archive"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_FAILED", e.message ?: e.toString(), null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun queryDownloadsArchiveInfo(fileName: String): Map<String, Any>? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val projection = arrayOf(
                MediaStore.Downloads._ID,
                MediaStore.Downloads.SIZE,
                MediaStore.Downloads.DATE_MODIFIED,
            )
            val sel = "${MediaStore.Downloads.DISPLAY_NAME} = ? AND ${MediaStore.Downloads.RELATIVE_PATH} = ?"
            val args = arrayOf(fileName, "${Environment.DIRECTORY_DOWNLOADS}/TubeVault/")
            contentResolver.query(collection, projection, sel, args, null)?.use { c ->
                if (c.moveToFirst()) {
                    val id = c.getLong(0)
                    val size = c.getLong(1).coerceAtLeast(0L)
                    val modSec = c.getLong(2).coerceAtLeast(0L)
                    val uri = ContentUris.withAppendedId(collection, id)
                    return mapOf(
                        "uri" to uri.toString(),
                        "path" to "Download/TubeVault/$fileName",
                        "sizeBytes" to size,
                        "modifiedMs" to (modSec * 1000L),
                    )
                }
            }
            return null
        } else {
            val file = File(File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "TubeVault"), fileName)
            if (!file.exists()) return null
            return mapOf(
                "uri" to "",
                "path" to file.absolutePath,
                "sizeBytes" to file.length(),
                "modifiedMs" to file.lastModified(),
            )
        }
    }

    private fun writeDownloadsArchive(
        sourcePath: String,
        fileName: String,
        result: MethodChannel.Result,
    ) {
        val srcFile = File(sourcePath)
        if (!srcFile.exists()) {
            mainHandler.post { result.error("MISSING_SOURCE", "Archive temp file missing: $sourcePath", null) }
            return
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            try {
                val outDir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "TubeVault")
                outDir.mkdirs()
                val tmp = File(outDir, "$fileName.tmp")
                val dest = File(outDir, fileName)
                FileInputStream(srcFile).use { input ->
                    FileOutputStream(tmp).use { output ->
                        input.copyTo(output, bufferSize = 256 * 1024)
                    }
                }
                if (dest.exists()) dest.delete()
                if (!tmp.renameTo(dest)) {
                    tmp.copyTo(dest, overwrite = true)
                    tmp.delete()
                }
                mainHandler.post {
                    result.success(
                        mapOf(
                            "uri" to "",
                            "path" to dest.absolutePath,
                            "sizeBytes" to dest.length(),
                        ),
                    )
                }
            } catch (e: Exception) {
                mainHandler.post { result.error("ARCHIVE_WRITE_FAILED", e.message ?: e.toString(), null) }
            }
            return
        }

        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val relPath = "${Environment.DIRECTORY_DOWNLOADS}/TubeVault/"
        val sel = "${MediaStore.Downloads.DISPLAY_NAME} = ? AND ${MediaStore.Downloads.RELATIVE_PATH} = ?"
        val args = arrayOf(fileName, relPath)
        var existingUri: Uri? = null
        contentResolver.query(collection, arrayOf(MediaStore.Downloads._ID), sel, args, null)?.use { c ->
            if (c.moveToFirst()) {
                existingUri = ContentUris.withAppendedId(collection, c.getLong(0))
            }
        }

        try {
            val targetUri: Uri
            val isNew: Boolean
            if (existingUri != null) {
                targetUri = existingUri!!
                isNew = false
                streamCopyToMediaStoreUri(srcFile, targetUri, markPending = true)
            } else {
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                    put(MediaStore.Downloads.MIME_TYPE, "application/zip")
                    put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                targetUri = contentResolver.insert(collection, values)
                    ?: throw IllegalStateException("MediaStore returned null URI")
                isNew = true
                try {
                    streamCopyToMediaStoreUri(srcFile, targetUri, markPending = false)
                } catch (e: Exception) {
                    if (isNew) contentResolver.delete(targetUri, null, null)
                    throw e
                }
                val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                contentResolver.update(targetUri, done, null, null)
            }

            mainHandler.post {
                result.success(
                    mapOf(
                        "uri" to targetUri.toString(),
                        "path" to "Download/TubeVault/$fileName",
                        "sizeBytes" to srcFile.length(),
                    ),
                )
            }
        } catch (se: SecurityException) {
            val target = existingUri
            if (target == null) {
                mainHandler.post { result.error("PERMISSION_DENIED", se.message ?: se.toString(), null) }
                return
            }
            mainHandler.post {
                if (pendingArchiveResult != null) {
                    result.error("BUSY", "Another archive write consent dialog is already open.", null)
                    return@post
                }
                try {
                    val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        MediaStore.createWriteRequest(contentResolver, listOf(target))
                    } else {
                        (se as? RecoverableSecurityException)?.userAction?.actionIntent
                    }
                    if (pi == null) {
                        result.error("PERMISSION_DENIED", "Cannot overwrite existing archive after reinstall.", null)
                        return@post
                    }
                    pendingArchiveResult = result
                    pendingArchiveSourcePath = sourcePath
                    pendingArchiveTargetUri = target
                    @Suppress("DEPRECATION")
                    startIntentSenderForResult(pi.intentSender, archiveWriteConsentCode, null, 0, 0, 0)
                } catch (e: Exception) {
                    result.error("CONSENT_FAILED", e.message ?: e.toString(), null)
                }
            }
        } catch (e: Exception) {
            mainHandler.post { result.error("ARCHIVE_WRITE_FAILED", e.message ?: e.toString(), null) }
        }
    }

    private fun streamCopyToMediaStoreUri(srcFile: File, targetUri: Uri, markPending: Boolean) {
        if (markPending) {
            val pending = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 1) }
            contentResolver.update(targetUri, pending, null, null)
        }
        try {
            contentResolver.openOutputStream(targetUri, "wt")?.use { output ->
                FileInputStream(srcFile).use { input ->
                    input.copyTo(output, bufferSize = 256 * 1024)
                }
            } ?: throw IllegalStateException("Failed to open output stream for $targetUri")
        } finally {
            if (markPending) {
                val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                try { contentResolver.update(targetUri, done, null, null) } catch (_: Exception) {}
            }
        }
    }

    private fun runMediaStoreScan(result: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val items = AndroidMediaScanner.scanMediaStore(this)
                mainHandler.post { result.success(items) }
            } catch (e: Exception) {
                mainHandler.post { result.error("SCAN_FAILED", e.message ?: e.toString(), null) }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == mediaPermRequestCode) {
            val pending = pendingMediaPermResult
            pendingMediaPermResult = null
            if (pending == null) return
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                runMediaStoreScan(pending)
            } else {
                pending.error("PERMISSION_DENIED", "Audio library permission was denied.", null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)

        when (requestCode) {
            loginRequestCode -> {
                val pending = pendingLoginResult
                pendingLoginResult = null
                if (pending == null) return
                if (resultCode == Activity.RESULT_OK && data != null) {
                    pending.success(
                        mapOf(
                            "cookie" to (data.getStringExtra(YtmLoginActivity.EXTRA_COOKIE) ?: ""),
                            "youtubeCookie" to (data.getStringExtra(YtmLoginActivity.EXTRA_YOUTUBE_COOKIE) ?: ""),
                            "driveCookie" to (data.getStringExtra(YtmLoginActivity.EXTRA_DRIVE_COOKIE) ?: ""),
                            "driveApiKey" to (data.getStringExtra(YtmLoginActivity.EXTRA_DRIVE_API_KEY) ?: ""),
                            "visitorId" to (data.getStringExtra(YtmLoginActivity.EXTRA_VISITOR_DATA) ?: ""),
                            "authUser" to (data.getStringExtra(YtmLoginActivity.EXTRA_AUTH_USER) ?: "0"),
                            "driveAuthUser" to (data.getStringExtra(YtmLoginActivity.EXTRA_DRIVE_AUTH_USER) ?: "0"),
                            "userAgent" to (data.getStringExtra(YtmLoginActivity.EXTRA_USER_AGENT) ?: ""),
                        ),
                    )
                } else {
                    pending.success(null)
                }
            }
            folderPickerRequestCode -> {
                val pending = pendingFolderResult
                pendingFolderResult = null
                if (pending == null) return
                val treeUri = data?.data
                if (resultCode == Activity.RESULT_OK && treeUri != null) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            treeUri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                    } catch (_: Exception) {}
                    ioExecutor.execute {
                        try {
                            val items = AndroidMediaScanner.scanDocumentTree(this, treeUri)
                            mainHandler.post { pending.success(items) }
                        } catch (e: Exception) {
                            mainHandler.post { pending.error("SCAN_FAILED", e.message ?: e.toString(), null) }
                        }
                    }
                } else {
                    pending.success(null)
                }
            }
            archiveWriteConsentCode -> {
                val pending = pendingArchiveResult
                val srcPath = pendingArchiveSourcePath
                val targetUri = pendingArchiveTargetUri
                pendingArchiveResult = null
                pendingArchiveSourcePath = null
                pendingArchiveTargetUri = null
                if (pending == null || srcPath == null || targetUri == null) return
                if (resultCode == Activity.RESULT_OK) {
                    ioExecutor.execute {
                        try {
                            val srcFile = File(srcPath)
                            streamCopyToMediaStoreUri(srcFile, targetUri, markPending = true)
                            mainHandler.post {
                                pending.success(
                                    mapOf(
                                        "uri" to targetUri.toString(),
                                        "path" to "Download/TubeVault/${srcFile.name}",
                                        "sizeBytes" to srcFile.length(),
                                    ),
                                )
                            }
                        } catch (e: Exception) {
                            mainHandler.post {
                                pending.error("ARCHIVE_WRITE_FAILED", e.message ?: e.toString(), null)
                            }
                        }
                    }
                } else {
                    pending.error("PERMISSION_DENIED", "Overwrite permission declined by user.", null)
                }
            }
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        listOf(pendingLoginResult, pendingFolderResult, pendingMediaPermResult, pendingArchiveResult).forEach { pending ->
            try {
                pending?.error("DESTROYED", "Activity destroyed before completing.", null)
            } catch (_: Exception) {}
        }
        pendingLoginResult = null
        pendingFolderResult = null
        pendingMediaPermResult = null
        pendingArchiveResult = null
        pendingArchiveSourcePath = null
        pendingArchiveTargetUri = null
        ioExecutor.shutdown()
        convertExecutor.shutdown()
        super.onDestroy()
    }
}
