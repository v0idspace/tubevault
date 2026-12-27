import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/hash_utils.dart';

/// Contained one-time Android login screen for YouTube Music.
///
/// Opens only while authenticating, captures ALL cookies (including HttpOnly
/// `SID`, `HSID`, `SSID`, `__Secure-3PAPISID`) via native `android.webkit.CookieManager`,
/// and immediately disposes itself when returning the [YtmBrowserAuth].
class YtmLoginWebViewScreen extends StatefulWidget {
  const YtmLoginWebViewScreen({super.key});

  @override
  State<YtmLoginWebViewScreen> createState() => _YtmLoginWebViewScreenState();
}

class _YtmLoginWebViewScreenState extends State<YtmLoginWebViewScreen> {
  static const _cookieChannel = MethodChannel('dev.voidspace.tubevault/cookies');
  static const _loginUrl =
      'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F';
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  late final WebViewController _controller;
  double _progress = 0;
  bool _captured = false;
  bool _readyToCapture = false;
  String _status = 'Sign in to Google to connect YouTube Music uploads.';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_desktopUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100.0);
          },
          onPageFinished: (url) => _checkForSession(url),
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));
  }

  Future<void> _checkForSession(String url, {bool forcePop = false}) async {
    if (_captured) return;
    final uri = Uri.tryParse(url);
    final isOnYtm = uri != null && uri.host.endsWith('music.youtube.com');
    if (!isOnYtm && !forcePop) return;

    try {
      final rawCookies =
          (await _cookieChannel.invokeMethod<String>('getCookies', {'url': 'https://music.youtube.com'})) ??
              '';
      if (rawCookies.isEmpty) {
        if (mounted && forcePop) {
          setState(() => _status = 'No YouTube Music cookies yet — finish signing in first.');
        }
        return;
      }

      // Throws FormatException if __Secure-3PAPISID / SAPISID isn't present yet.
      HashUtils.extractSapisidFromCookie(rawCookies);

      final auth = YtmBrowserAuth(
        cookie: rawCookies,
        authUser: '0',
        origin: 'https://music.youtube.com',
        userAgent: _desktopUserAgent,
      );

      if (mounted) {
        setState(() {
          _readyToCapture = true;
          _status = 'Session detected! Finishing up...';
        });
      }

      if (isOnYtm || forcePop) {
        _captured = true;
        if (mounted) Navigator.pop(context, auth);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _readyToCapture = false;
          _status = forcePop
              ? 'Not signed in yet. Complete Google sign-in and wait for music.youtube.com to load.'
              : 'Sign in with your Google account to finish connecting.';
        });
      }
    }
  }

  Future<void> _resetCookies() async {
    await _cookieChannel.invokeMethod<bool>('clearCookies');
    await _controller.loadRequest(Uri.parse(_loginUrl));
    if (mounted) {
      setState(() {
        _readyToCapture = false;
        _status = 'Cookies cleared. Sign in to the account you want to use.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('YouTube Music Sign-In'),
        actions: [
          IconButton(
            tooltip: 'Clear cookies & restart',
            onPressed: _resetCookies,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.tonal(
              onPressed: () async {
                final currentUrl = (await _controller.currentUrl()) ?? '';
                await _checkForSession(currentUrl, forcePop: true);
              },
              child: const Text('Done'),
            ),
          ),
        ],
        bottom: _progress < 1.0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(value: _progress),
              )
            : null,
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: _readyToCapture
                ? TubeVaultTheme.statusOkColor(context).withValues(alpha: 0.16)
                : Theme.of(context).colorScheme.surfaceContainerLow,
            child: Text(
              _status,
              style: text.bodySmall,
            ),
          ),
          Expanded(
            child: WebViewWidget(controller: _controller),
          ),
        ],
      ),
    );
  }
}
