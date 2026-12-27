package dev.voidspace.tubevault

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * Native one-time YouTube Music login Activity modeled after Metrolist,
 * Echo-Music, and LastWave-Native:
 *
 * - Uses the device's REAL default WebView User-Agent and ONLY strips `; wv`
 *   and `Version/X.X ` so Sec-CH-UA client hints match perfectly (avoids
 *   Google's "This browser or app may not be secure" block).
 * - Enables DOM storage, database, and third-party cookies for Google 2FA.
 * - Reads ALL cookies (including HttpOnly) from CookieManager plus
 *   `VISITOR_DATA` and `SESSION_INDEX` from `window.yt.config_`.
 */
class YtmLoginActivity : Activity() {
    companion object {
        const val EXTRA_COOKIE = "cookie"
        const val EXTRA_VISITOR_DATA = "visitor_data"
        const val EXTRA_AUTH_USER = "auth_user"
        const val EXTRA_USER_AGENT = "user_agent"
        private const val LOGIN_URL =
            "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fmusic.youtube.com"
        private const val YTM_ORIGIN = "https://music.youtube.com"
    }

    private var webView: WebView? = null
    private var statusView: TextView? = null
    private var progressBar: ProgressBar? = null
    private var finished = false
    private var cleanUa: String = ""
    private val mainHandler = Handler(Looper.getMainLooper())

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
            text = "YouTube Music Sign-In"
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
            setOnClickListener { attemptCapture(forceNotify = true) }
        }
        topBar.addView(title)
        topBar.addView(resetBtn)
        topBar.addView(doneBtn)

        statusView = TextView(this).apply {
            text = "Sign in to your Google account. This window closes automatically once connected."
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
                if (url.startsWith(YTM_ORIGIN)) {
                    mainHandler.postDelayed({ attemptCapture(forceNotify = false) }, 600)
                }
            }

            override fun onPageFinished(view: WebView, url: String?) {
                super.onPageFinished(view, url)
                if (url != null && url.startsWith(YTM_ORIGIN)) {
                    mainHandler.postDelayed({ attemptCapture(forceNotify = false) }, 600)
                }
            }

            override fun onRenderProcessGone(
                view: WebView?,
                detail: android.webkit.RenderProcessGoneDetail?,
            ): Boolean {
                if (!finished) {
                    finished = true
                    setResult(RESULT_CANCELED)
                }
                webView?.apply {
                    stopLoading()
                    removeAllViews()
                    destroy()
                }
                webView = null
                if (!isFinishing && !isDestroyed) finish()
                return true
            }
        }

        wv.loadUrl(LOGIN_URL)
    }

    private fun attemptCapture(forceNotify: Boolean) {
        if (finished || isFinishing || isDestroyed) return
        val wv = webView ?: return
        val cookie = CookieManager.getInstance().getCookie(YTM_ORIGIN).orEmpty()
        val hasSapisid = cookie.contains("__Secure-3PAPISID=") || cookie.contains("SAPISID=")
        if (!hasSapisid) {
            if (forceNotify) {
                statusView?.text = "Not signed in yet — finish signing in until YouTube Music loads."
            }
            return
        }

        val currentUrl = wv.url.orEmpty()
        if (!currentUrl.startsWith(YTM_ORIGIN) && !forceNotify) return

        statusView?.text = "Session detected — capturing tokens..."
        wv.evaluateJavascript(
            "(function(){try{var c=window.yt&&window.yt.config_;return JSON.stringify({v:c&&c.VISITOR_DATA||'',i:c&&c.SESSION_INDEX!=null?String(c.SESSION_INDEX):'0'});}catch(e){return JSON.stringify({v:'',i:'0'});}})()",
        ) { rawJson ->
            if (finished) return@evaluateJavascript
            var visitorData = ""
            var authUser = "0"
            try {
                // evaluateJavascript returns a JSON-encoded string literal
                val unwrapped = org.json.JSONTokener(rawJson).nextValue() as? String ?: "{}"
                val obj = org.json.JSONObject(unwrapped)
                visitorData = obj.optString("v", "")
                authUser = obj.optString("i", "0").ifBlank { "0" }
            } catch (_: Exception) {}

            finished = true
            val data = Intent().apply {
                putExtra(EXTRA_COOKIE, cookie)
                putExtra(EXTRA_VISITOR_DATA, visitorData)
                putExtra(EXTRA_AUTH_USER, authUser)
                putExtra(EXTRA_USER_AGENT, cleanUa)
            }
            setResult(RESULT_OK, data)
            finish()
        }
    }

    private fun resetAndReload() {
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
        val wv = webView
        if (wv != null && wv.canGoBack()) {
            wv.goBack()
        } else {
            setResult(RESULT_CANCELED)
            super.onBackPressed()
        }
    }

    override fun onDestroy() {
        finished = true
        mainHandler.removeCallbacksAndMessages(null)
        webView?.apply {
            stopLoading()
            removeAllViews()
            destroy()
        }
        webView = null
        super.onDestroy()
    }
}
