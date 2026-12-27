import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../../core/models/models.dart';
import '../../core/storage/secure_store.dart';

class GoogleOAuthService {
  GoogleOAuthService({
    required this._store,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final SecureStore _store;
  final http.Client _client;

  static const List<String> defaultScopes = [
    'openid',
    'email',
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/datastore',
    'https://www.googleapis.com/auth/cloud-platform',
  ];

  static const List<String> minimalScopes = [
    'openid',
    'email',
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/datastore',
  ];

  Future<OAuthCredentials?> getSavedCredentials() => _store.readOAuthCredentials();

  /// Returns a valid (auto-refreshed if expired) access token, or throws if signed out.
  Future<String> getValidAccessToken() async {
    final creds = await _store.readOAuthCredentials();
    if (creds == null || creds.accessToken.isEmpty) {
      throw StateError('Sign in with Google first.');
    }
    if (!creds.isExpired) return creds.accessToken;

    if (creds.refreshToken.isEmpty) {
      throw StateError('Your Google session expired. Please sign in again.');
    }

    final clientId = await _store.readOAuthClientId();
    final clientSecret = await _store.readOAuthClientSecret();
    if (clientId.isEmpty) {
      throw StateError('OAuth Client ID missing. Re-enter it in Accounts.');
    }

    final body = <String, String>{
      'client_id': clientId,
      'grant_type': 'refresh_token',
      'refresh_token': creds.refreshToken,
    };
    if (clientSecret.isNotEmpty) {
      body['client_secret'] = clientSecret;
    }

    final resp = await _client
        .post(Uri.parse('https://oauth2.googleapis.com/token'), body: body)
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw StateError(
        'Could not refresh Google token (${resp.statusCode}). Please sign in again.',
      );
    }

    final data = jsonDecode(resp.body) as Map<String, Object?>;
    final refreshed = OAuthCredentials(
      accessToken: data['access_token'] as String,
      refreshToken: (data['refresh_token'] as String?) ?? creds.refreshToken,
      expiresAt: DateTime.now()
          .toUtc()
          .add(Duration(seconds: (data['expires_in'] as int?) ?? 3600)),
      email: creds.email,
      scopes: creds.scopes,
    );
    await _store.writeOAuthCredentials(refreshed);
    return refreshed.accessToken;
  }

  /// Launches the system browser (zero WebView!) with PKCE S256 and captures the
  /// authorization code on a temporary `127.0.0.1:<ephemeral>` loopback HTTP server.
  Future<OAuthCredentials> signInWithLoopback({
    required String clientId,
    String clientSecret = '',
    bool includeCloudProvisionScope = true,
    Duration timeout = const Duration(minutes: 3),
    void Function(Uri authUrl)? onAuthUrlReady,
  }) async {
    final trimmedId = clientId.trim();
    final trimmedSecret = clientSecret.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError('Please provide your Google OAuth 2.0 Client ID.');
    }

    await _store.writeOAuthClientId(trimmedId);
    if (trimmedSecret.isNotEmpty) {
      await _store.writeOAuthClientSecret(trimmedSecret);
    }

    final verifier = _randomUrlSafe(64);
    final challenge = _pkceChallenge(verifier);
    final state = _randomUrlSafe(24);
    final scopes = includeCloudProvisionScope ? defaultScopes : minimalScopes;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/callback';

    final authUrl = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': trimmedId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': scopes.join(' '),
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });

    onAuthUrlReady?.call(authUrl);

    try {
      final launched = await launchUrl(authUrl, mode: LaunchMode.externalApplication);
      if (!launched) {
        throw StateError('Could not open the system browser for Google sign-in.');
      }

      final code = await _awaitCallbackCode(server, expectedState: state, timeout: timeout);
      return await _exchangeCode(
        code: code,
        redirectUri: redirectUri,
        verifier: verifier,
        clientId: trimmedId,
        clientSecret: trimmedSecret,
        scopes: scopes,
      );
    } finally {
      await server.close(force: true);
    }
  }

  /// Fallback when a user wants to paste a Google OAuth Bearer access token directly.
  Future<OAuthCredentials> saveManualAccessToken(String accessToken) async {
    final token = accessToken.trim().replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '');
    if (token.isEmpty) {
      throw ArgumentError('Access token cannot be empty.');
    }
    final email = await _fetchUserEmail(token);
    final creds = OAuthCredentials(
      accessToken: token,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 55)),
      email: email,
      scopes: defaultScopes,
    );
    await _store.writeOAuthCredentials(creds);
    return creds;
  }

  Future<void> signOut() => _store.clearOAuthCredentials();

  Future<String> _awaitCallbackCode(
    HttpServer server, {
    required String expectedState,
    required Duration timeout,
  }) async {
    final completer = Completer<String>();
    final sub = server.listen((request) async {
      final qp = request.uri.queryParameters;
      final error = qp['error'];
      final code = qp['code'];
      final state = qp['state'];

      if (request.uri.path != '/callback') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      if (error != null) {
        _writeHtmlResponse(
          request.response,
          HttpStatus.badRequest,
          'Sign-in cancelled',
          'Google returned: $error. You can close this tab and return to TubeVault.',
        );
        if (!completer.isCompleted) {
          completer.completeError(StateError('Google OAuth error: $error'));
        }
        return;
      }

      if (state != expectedState || code == null || code.isEmpty) {
        _writeHtmlResponse(
          request.response,
          HttpStatus.badRequest,
          'Invalid OAuth callback',
          'State mismatch or missing authorization code. Please retry from TubeVault.',
        );
        if (!completer.isCompleted) {
          completer.completeError(StateError('Invalid OAuth callback state.'));
        }
        return;
      }

      _writeHtmlResponse(
        request.response,
        HttpStatus.ok,
        'Connected to TubeVault',
        'Authentication succeeded! You can close this browser tab and return to TubeVault.',
      );
      if (!completer.isCompleted) {
        completer.complete(code);
      }
    });

    try {
      return await completer.future.timeout(
        timeout,
        onTimeout: () => throw TimeoutException('Google sign-in timed out.'),
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<OAuthCredentials> _exchangeCode({
    required String code,
    required String redirectUri,
    required String verifier,
    required String clientId,
    required String clientSecret,
    required List<String> scopes,
  }) async {
    final body = <String, String>{
      'client_id': clientId,
      'code': code,
      'code_verifier': verifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirectUri,
    };
    if (clientSecret.isNotEmpty) {
      body['client_secret'] = clientSecret;
    }

    final resp = await _client
        .post(Uri.parse('https://oauth2.googleapis.com/token'), body: body)
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw StateError(
        'Token exchange failed (${resp.statusCode}): ${resp.body}',
      );
    }

    final data = jsonDecode(resp.body) as Map<String, Object?>;
    final accessToken = data['access_token'] as String;
    final refreshToken = (data['refresh_token'] as String?) ?? '';
    final expiresIn = (data['expires_in'] as int?) ?? 3600;
    final email = await _fetchUserEmail(accessToken);

    final creds = OAuthCredentials(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().toUtc().add(Duration(seconds: expiresIn)),
      email: email,
      scopes: scopes,
    );
    await _store.writeOAuthCredentials(creds);
    return creds;
  }

  Future<String> _fetchUserEmail(String accessToken) async {
    try {
      final resp = await _client
          .get(
            Uri.parse('https://www.googleapis.com/oauth2/v3/userinfo'),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final json = jsonDecode(resp.body) as Map<String, Object?>;
        return (json['email'] as String?) ?? '';
      }
    } catch (_) {}
    return '';
  }

  void _writeHtmlResponse(HttpResponse response, int status, String title, String message) {
    final safeTitle = const HtmlEscape().convert(title);
    final safeMessage = const HtmlEscape().convert(message);
    response.statusCode = status;
    response.headers.contentType = ContentType.html;
    response.write('''
<!doctype html>
<html>
<head><meta charset="utf-8"><title>$safeTitle</title>
<style>
  body { font-family: system-ui, -apple-system, sans-serif; background:#0F1117; color:#F2F4F8;
         display:flex; align-items:center; justify-content:center; height:100vh; margin:0; }
  .card { background:#181C26; padding:32px 36px; border-radius:16px; max-width:420px;
          border:1px solid #2A3142; text-align:center; }
  h1 { margin:0 0 12px; font-size:22px; }
  p { margin:0; color:#A8B2C5; line-height:1.5; }
</style></head>
<body><div class="card"><h1>$safeTitle</h1><p>$safeMessage</p></div></body>
</html>
''');
    response.close();
  }

  static String _randomUrlSafe(int length) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final rng = Random.secure();
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static String _pkceChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }
}
