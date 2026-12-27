package dev.voidspace.tubevault

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * Single unified Google/YouTube login Activity with an explicit state machine:
 *
 * `IDLE_LOGIN -> CAPTURING_MUSIC -> HOP_YOUTUBE (4s cap) -> HOP_DRIVE (4s cap) -> DONE`
 *
 * Guarantees:
 * - Preserves real WebView User-Agent (stripping only `; wv` and `Version/X.X `) so
 *   Sec-CH-UA client hints match Google's sign-in checks.
 * - Captures host-only `OSID` cookies on `www.youtube.com` and `drive.google.com`.
 * - Once `musicCookie` + `SAPISID` are captured, ANY timeout, redirect, CAPTCHA,
 *   renderer crash, or back-press during the YouTube/Drive hops still returns
 *   `RESULT_OK` with the valid music login preserved (`driveCookie` left blank).
 */
class YtmLoginActivity : Activity() {
    companion object {
        const val EXTRA_COOKIE = "cookie"
        const val EXTRA_YOUTUBE_COOKIE = "youtube_cookie"
        const val EXTRA_DRIVE_COOKIE = "drive_cookie"
        const val EXTRA_VISITOR_DATA = "visitor_data"
        const val EXTRA_AUTH_USER = "auth_user"
        const val EXTRA_DRIVE_AUTH_USER = "drive_auth_user"
        const val EXTRA_USER_AGENT = "user_agent"
        const val EXTRA_DRIVE_API_KEY = "drive_api_key"
        const val EXTRA_DRIVE_API_HOST = "drive_api_host"

        private const val LOGIN_URL =
            "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fmusic.youtube.com"
        private const val YTM_ORIGIN = "https://music.youtube.com"
        private const val YT_ORIGIN = "https://www.youtube.com"
        private const val DRIVE_ORIGIN = "https://drive.google.com"
        private const val DRIVE_URL = "https://drive.google.com/drive/my-drive"
        private const val HOP_TIMEOUT_MS = 4_000L
        private const val DRIVE_HOP_TIMEOUT_MS = 9_000L
    }

    private enum class LoginStage {
        IDLE_LOGIN,
        CAPTURING_MUSIC,
        HOP_YOUTUBE,
        HOP_DRIVE,
        DONE,
    }

    private var stage = LoginStage.IDLE_LOGIN
    private var webView: WebView? = null
    private var statusView: TextView? = null
    private var progressBar: ProgressBar? = null
    private var cleanUa: String = ""
    private val mainHandler = Handler(Looper.getMainLooper())
    private var hopTimeoutRunnable: Runnable? = null

    private var musicCookie: String = ""
    private var youtubeCookie: String = ""
    private var driveCookie: String = ""
    private var visitorData: String = ""
    private var ytmAuthUser: String = "0"
    private var driveAuthUser: String = "0"
    private var driveApiKey: String = ""
    private var driveApiHost: String = ""
    private var driveProbeCount = 0
    private var drivePageFinished = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            setBackgroundColor(0xFF0E1117.toInt())
        }

        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(24, 18, 24, 18)
            setBackgroundColor(0xFF12161F.toInt())
        }
        val title = TextView(this).apply {
            text = "TubeVault Sign-In"
            textSize = 18f
            setTextColor(0xFFF2F4F8.toInt())
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val resetBtn = Button(this).apply {
            text = "Reset"
            setOnClickListener { resetAndReload() }
        }
        val doneBtn = Button(this).apply {
            text = "Done"
            setOnClickListener {
                if (musicCookie.isNotEmpty()) {
                    finishWithSession()
                } else {
                    attemptCaptureMusic(forceNotify = true)
                }
            }
        }
        topBar.addView(title)
        topBar.addView(resetBtn)
        topBar.addView(doneBtn)

        statusView = TextView(this).apply {
            text = "Sign in once to connect Playlists, YouTube Music, and Google Drive sync."
            textSize = 12f
            setTextColor(0xFFB5BECE.toInt())
            setPadding(24, 10, 24, 10)
            setBackgroundColor(0xFF161B24.toInt())
        }

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                6,
            )
        }

        val wv = WebView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
        }
        webView = wv

        root.addView(topBar)
        root.addView(statusView)
        root.addView(progressBar)
        root.addView(wv)
        setContentView(root)

        val defaultUa = WebSettings.getDefaultUserAgent(this)
        cleanUa = defaultUa
            .replace("; wv", "")
            .replace(Regex("Version/\\d+\\.\\d+\\s*"), "")
            .trim()

        val cm = CookieManager.getInstance()
        cm.setAcceptCookie(true)
        cm.setAcceptThirdPartyCookies(wv, true)
        if (intent.getBooleanExtra("clear_cookies", true)) {
            cm.removeAllCookies(null)
            cm.flush()
            WebStorage.getInstance().deleteAllData()
        }

        wv.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            javaScriptCanOpenWindowsAutomatically = true
            setSupportMultipleWindows(false)
            allowFileAccess = false
            allowContentAccess = false
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            cacheMode = WebSettings.LOAD_DEFAULT
            userAgentString = cleanUa
        }

        wv.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                progressBar?.progress = newProgress
                progressBar?.visibility = if (newProgress >= 100) ProgressBar.GONE else ProgressBar.VISIBLE
            }
        }

        wv.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val scheme = request.url.scheme?.lowercase() ?: return true
                return scheme != "http" && scheme != "https"
            }

            override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
                super.doUpdateVisitedHistory(view, url, isReload)
                if (stage == LoginStage.IDLE_LOGIN && url.startsWith(YTM_ORIGIN)) {
                    mainHandler.postDelayed({ attemptCaptureMusic(forceNotify = false) }, 600)
                }
            }

            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?,
            ): WebResourceResponse? {
                if (stage == LoginStage.HOP_DRIVE && request != null && driveApiKey.isEmpty() && driveProbeCount < 45) {
                    val uri = request.url
                    val host = uri.host?.lowercase().orEmpty()
                    if (host.contains("clients6.google.com") || host.contains("googleapis.com")) {
                        driveProbeCount++
                        val key = try {
                            uri.getQueryParameter("key").orEmpty()
                        } catch (_: Exception) {
                            ""
                        }
                        if (key.startsWith("AIzaSy")) {
                            driveApiKey = key
                            driveApiHost = host
                            if (drivePageFinished) {
                                mainHandler.postDelayed({ finishWithSession() }, 900)
                            }
                        }
                    }
                }
                return null
            }

            override fun onPageFinished(view: WebView, url: String?) {
                super.onPageFinished(view, url)
                val u = url.orEmpty()
                when (stage) {
                    LoginStage.IDLE_LOGIN -> {
                        if (u.startsWith(YTM_ORIGIN)) {
                            mainHandler.postDelayed({ attemptCaptureMusic(forceNotify = false) }, 600)
                        }
                    }
                    LoginStage.HOP_YOUTUBE -> {
                        if (u.startsWith(YT_ORIGIN)) {
                            captureYoutubeAndAdvance()
                        }
                    }
                    LoginStage.HOP_DRIVE -> {
                        if (u.startsWith("https://accounts.google.com") || u.contains("/challenge") || u.contains("consent.google.com")) {
                            driveCookie = ""
                            finishWithSession()
                        } else if (u.startsWith(DRIVE_ORIGIN)) {
                            drivePageFinished = true
                            driveCookie = CookieManager.getInstance().getCookie(DRIVE_ORIGIN).orEmpty()
                            val match = Regex("/drive/u/(\\d+)").find(u)
                            driveAuthUser = match?.groupValues?.get(1) ?: "0"
                            mainHandler.postDelayed({ captureDriveAndFinish() }, 2_500)
                        }
                    }
                    else -> {}
                }
            }

            override fun onRenderProcessGone(
                view: WebView?,
                detail: RenderProcessGoneDetail?,
            ): Boolean {
                cancelHopTimeout()
                if (musicCookie.isNotEmpty()) {
                    finishWithSession()
                } else if (stage != LoginStage.DONE) {
                    stage = LoginStage.DONE
                    setResult(RESULT_CANCELED)
                    destroyWebView()
                    if (!isFinishing && !isDestroyed) finish()
                }
                return true
            }
        }

        wv.loadUrl(LOGIN_URL)
    }

    private fun attemptCaptureMusic(forceNotify: Boolean) {
        if (stage != LoginStage.IDLE_LOGIN || isFinishing || isDestroyed) return
        val wv = webView ?: return
        val cm = CookieManager.getInstance()
        val cookie = cm.getCookie(YTM_ORIGIN).orEmpty()
        val hasSapisid = cookie.contains("__Secure-3PAPISID=") ||
            cookie.contains("SAPISID=") ||
            cookie.contains("__Secure-1PAPISID=")
        if (!hasSapisid) {
            if (forceNotify) {
                statusView?.text = "Not signed in yet — finish signing in until YouTube Music loads."
            }
            return
        }

        val currentUrl = wv.url.orEmpty()
        if (!currentUrl.startsWith(YTM_ORIGIN) && !forceNotify) return

        stage = LoginStage.CAPTURING_MUSIC
        musicCookie = cookie
        statusView?.text = "Connected YouTube Music — capturing YouTube & Drive sessions..."

        wv.evaluateJavascript(
            "(function(){try{var c=window.yt&&window.yt.config_;return JSON.stringify({v:c&&c.VISITOR_DATA||'',i:c&&c.SESSION_INDEX!=null?String(c.SESSION_INDEX):'0'});}catch(e){return JSON.stringify({v:'',i:'0'});}})()",
        ) { rawJson ->
            if (stage != LoginStage.CAPTURING_MUSIC || isFinishing || isDestroyed) return@evaluateJavascript
            try {
                val unwrapped = org.json.JSONTokener(rawJson).nextValue() as? String ?: "{}"
                val obj = org.json.JSONObject(unwrapped)
                visitorData = obj.optString("v", "")
                ytmAuthUser = obj.optString("i", "0").ifBlank { "0" }
            } catch (_: Exception) {}
            startYoutubeHop()
        }
    }

    private fun startYoutubeHop() {
        if (stage == LoginStage.DONE || isFinishing || isDestroyed) return
        val wv = webView ?: run {
            finishWithSession()
            return
        }
        stage = LoginStage.HOP_YOUTUBE
        statusView?.text = "Capturing YouTube playlists session..."
        scheduleHopTimeout {
            // Grab whatever cookies exist for www.youtube.com and continue to Drive.
            if (stage == LoginStage.HOP_YOUTUBE) {
                captureYoutubeAndAdvance()
            }
        }
        wv.loadUrl(YT_ORIGIN)
    }

    private fun captureYoutubeAndAdvance() {
        if (stage != LoginStage.HOP_YOUTUBE || isFinishing || isDestroyed) return
        cancelHopTimeout()
        youtubeCookie = CookieManager.getInstance().getCookie(YT_ORIGIN).orEmpty()
        startDriveHop()
    }

    private fun startDriveHop() {
        if (stage == LoginStage.DONE || isFinishing || isDestroyed) return
        val wv = webView ?: run {
            finishWithSession()
            return
        }
        stage = LoginStage.HOP_DRIVE
        driveProbeCount = 0
        drivePageFinished = false
        statusView?.text = "Capturing Google Drive backup session..."
        scheduleHopTimeout(DRIVE_HOP_TIMEOUT_MS) {
            if (stage == LoginStage.HOP_DRIVE) {
                driveCookie = CookieManager.getInstance().getCookie(DRIVE_ORIGIN).orEmpty()
                finishWithSession()
            }
        }
        wv.loadUrl(DRIVE_URL)
    }

    private fun captureDriveAndFinish() {
        if (stage != LoginStage.HOP_DRIVE || isFinishing || isDestroyed) return
        cancelHopTimeout()
        driveCookie = CookieManager.getInstance().getCookie(DRIVE_ORIGIN).orEmpty()
        val wv = webView
        if (wv == null) {
            finishWithSession()
            return
        }
        // Detect Drive's authuser index from URL path `/drive/u/<idx>/` if present.
        val match = Regex("/drive/u/(\\d+)").find(wv.url.orEmpty())
        driveAuthUser = match?.groupValues?.get(1) ?: "0"
        finishWithSession()
    }

    private fun scheduleHopTimeout(timeoutMs: Long = HOP_TIMEOUT_MS, action: () -> Unit) {
        cancelHopTimeout()
        val r = Runnable { action() }
        hopTimeoutRunnable = r
        mainHandler.postDelayed(r, timeoutMs)
    }

    private fun cancelHopTimeout() {
        hopTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        hopTimeoutRunnable = null
    }

    private fun finishWithSession() {
        if (stage == LoginStage.DONE) return
        stage = LoginStage.DONE
        cancelHopTimeout()
        CookieManager.getInstance().flush()
        val data = Intent().apply {
            putExtra(EXTRA_COOKIE, musicCookie)
            putExtra(EXTRA_YOUTUBE_COOKIE, youtubeCookie)
            putExtra(EXTRA_DRIVE_COOKIE, driveCookie)
            putExtra(EXTRA_VISITOR_DATA, visitorData)
            putExtra(EXTRA_AUTH_USER, ytmAuthUser)
            putExtra(EXTRA_DRIVE_AUTH_USER, driveAuthUser)
            putExtra(EXTRA_USER_AGENT, cleanUa)
            putExtra(EXTRA_DRIVE_API_KEY, driveApiKey)
            putExtra(EXTRA_DRIVE_API_HOST, driveApiHost)
        }
        setResult(RESULT_OK, data)
        destroyWebView()
        if (!isFinishing && !isDestroyed) finish()
    }

    private fun resetAndReload() {
        cancelHopTimeout()
        stage = LoginStage.IDLE_LOGIN
        musicCookie = ""
        youtubeCookie = ""
        driveCookie = ""
        visitorData = ""
        ytmAuthUser = "0"
        driveAuthUser = "0"
        driveApiKey = ""
        driveApiHost = ""
        driveProbeCount = 0
        drivePageFinished = false
        val cm = CookieManager.getInstance()
        cm.removeAllCookies {
            cm.flush()
            WebStorage.getInstance().deleteAllData()
            webView?.clearCache(true)
            webView?.clearHistory()
            webView?.loadUrl(LOGIN_URL)
            statusView?.text = "Cleared cookies. Sign in again."
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // If user cancels mid-hop AFTER musicCookie was captured, keep the valid login!
        if (musicCookie.isNotEmpty()) {
            finishWithSession()
            return
        }
        val wv = webView
        if (wv != null && wv.canGoBack()) {
            wv.goBack()
        } else {
            stage = LoginStage.DONE
            setResult(RESULT_CANCELED)
            super.onBackPressed()
        }
    }

    private fun destroyWebView() {
        webView?.apply {
            stopLoading()
            removeAllViews()
            destroy()
        }
        webView = null
    }

    override fun onDestroy() {
        stage = LoginStage.DONE
        cancelHopTimeout()
        mainHandler.removeCallbacksAndMessages(null)
        destroyWebView()
        super.onDestroy()
    }
}
