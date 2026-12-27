package dev.voidspace.tubevault

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import android.webkit.CookieManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val converterChannel = "dev.voidspace.tubevault/audio_converter"
    private val cookieChannel = "dev.voidspace.tubevault/cookies"
    private val mediaChannel = "dev.voidspace.tubevault/media_scanner"
    private val wakelockChannel = "dev.voidspace.tubevault/wakelock"

    private val loginRequestCode = 9421
    private val folderPickerRequestCode = 9422
    private val mediaPermRequestCode = 9423

    private var pendingLoginResult: MethodChannel.Result? = null
    private var pendingFolderResult: MethodChannel.Result? = null
    private var pendingMediaPermResult: MethodChannel.Result? = null

    // Keep file staging/scanning completely independent from audio transcoding so
    // a long Opus/WAV conversion never blocks parallel MP3/FLAC uploads.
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

        if (requestCode == loginRequestCode) {
            val pending = pendingLoginResult
            pendingLoginResult = null
            if (pending == null) return
            if (resultCode == Activity.RESULT_OK && data != null) {
                pending.success(
                    mapOf(
                        "cookie" to (data.getStringExtra(YtmLoginActivity.EXTRA_COOKIE) ?: ""),
                        "visitorId" to (data.getStringExtra(YtmLoginActivity.EXTRA_VISITOR_DATA) ?: ""),
                        "authUser" to (data.getStringExtra(YtmLoginActivity.EXTRA_AUTH_USER) ?: "0"),
                        "userAgent" to (data.getStringExtra(YtmLoginActivity.EXTRA_USER_AGENT) ?: ""),
                    ),
                )
            } else {
                pending.success(null)
            }
        } else if (requestCode == folderPickerRequestCode) {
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
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        listOf(pendingLoginResult, pendingFolderResult, pendingMediaPermResult).forEach { pending ->
            try {
                pending?.error("DESTROYED", "Activity destroyed before completing.", null)
            } catch (_: Exception) {}
        }
        pendingLoginResult = null
        pendingFolderResult = null
        pendingMediaPermResult = null
        ioExecutor.shutdown()
        convertExecutor.shutdown()
        super.onDestroy()
    }
}
