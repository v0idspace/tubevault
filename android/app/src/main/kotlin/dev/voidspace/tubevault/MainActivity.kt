package dev.voidspace.tubevault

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
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cookieChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCookies" -> {
                        val url = call.argument<String>("url") ?: "https://music.youtube.com"
                        val cookies = CookieManager.getInstance().getCookie(url) ?: ""
                        result.success(cookies)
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

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
