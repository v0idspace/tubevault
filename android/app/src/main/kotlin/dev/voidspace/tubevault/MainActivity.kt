package dev.voidspace.tubevault

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val converterChannel = "dev.voidspace.tubevault/audio_converter"
    private val cookieChannel = "dev.voidspace.tubevault/cookies"
    private val loginRequestCode = 9421
    private var pendingLoginResult: MethodChannel.Result? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                        executor.execute {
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
        }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
