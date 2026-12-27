import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/models.dart';

/// Encrypted key-value store backed by Android Keystore / Windows Credential Manager.
class SecureStore {
  SecureStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kOAuthCreds = 'tubevault_oauth_creds';
  static const _kOAuthClientId = 'tubevault_oauth_client_id';
  static const _kOAuthClientSecret = 'tubevault_oauth_client_secret';
  static const _kFirebaseProjectId = 'tubevault_firebase_project_id';
  static const _kYtmBrowserAuth = 'tubevault_ytm_browser_auth';

  // Optional compile-time defaults (never commit real secrets to git!).
  static const _envClientId = String.fromEnvironment('GOOGLE_OAUTH_CLIENT_ID');
  static const _envClientSecret = String.fromEnvironment('GOOGLE_OAUTH_CLIENT_SECRET');
  static const _envFirebaseProject = String.fromEnvironment('FIREBASE_PROJECT_ID');

  Future<OAuthCredentials?> readOAuthCredentials() async {
    final raw = await _storage.read(key: _kOAuthCreds);
    if (raw == null || raw.isEmpty) return null;
    try {
      return OAuthCredentials.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> writeOAuthCredentials(OAuthCredentials creds) =>
      _storage.write(key: _kOAuthCreds, value: jsonEncode(creds.toJson()));

  Future<void> clearOAuthCredentials() => _storage.delete(key: _kOAuthCreds);

  Future<String> readOAuthClientId() async {
    final stored = await _storage.read(key: _kOAuthClientId);
    return (stored != null && stored.isNotEmpty) ? stored : _envClientId;
  }

  Future<void> writeOAuthClientId(String value) =>
      _storage.write(key: _kOAuthClientId, value: value.trim());

  Future<String> readOAuthClientSecret() async {
    final stored = await _storage.read(key: _kOAuthClientSecret);
    return (stored != null && stored.isNotEmpty) ? stored : _envClientSecret;
  }

  Future<void> writeOAuthClientSecret(String value) =>
      _storage.write(key: _kOAuthClientSecret, value: value.trim());

  Future<String> readFirebaseProjectId() async {
    final stored = await _storage.read(key: _kFirebaseProjectId);
    return (stored != null && stored.isNotEmpty) ? stored : _envFirebaseProject;
  }

  Future<void> writeFirebaseProjectId(String value) =>
      _storage.write(key: _kFirebaseProjectId, value: value.trim());

  Future<void> clearFirebaseProjectId() => _storage.delete(key: _kFirebaseProjectId);

  Future<YtmBrowserAuth?> readYtmBrowserAuth() async {
    final raw = await _storage.read(key: _kYtmBrowserAuth);
    if (raw == null || raw.isEmpty) return null;
    try {
      return YtmBrowserAuth.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> writeYtmBrowserAuth(YtmBrowserAuth auth) =>
      _storage.write(key: _kYtmBrowserAuth, value: jsonEncode(auth.toJson()));

  Future<void> clearYtmBrowserAuth() => _storage.delete(key: _kYtmBrowserAuth);
}
