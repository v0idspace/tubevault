import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/models.dart';

/// Encrypted key-value store backed by Android Keystore / Windows Credential Manager.
///
/// v2.0 uses a single unified `GoogleBrowserSession` (with automatic one-time
/// migration from v1's `tubevault_ytm_browser_auth` key so upgrades stay logged in).
class SecureStore {
  SecureStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kSession = 'tubevault_google_browser_session_v2';
  static const _kLegacyYtmAuth = 'tubevault_ytm_browser_auth';
  static const _kBackupConfig = 'tubevault_backup_config_v2';

  Future<GoogleBrowserSession?> readBrowserSession() async {
    var raw = await _storage.read(key: _kSession);
    final migratedFromLegacy = raw == null || raw.isEmpty;
    if (migratedFromLegacy) {
      raw = await _storage.read(key: _kLegacyYtmAuth);
    }
    if (raw == null || raw.isEmpty) return null;
    try {
      final session = GoogleBrowserSession.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
      if (migratedFromLegacy && session.hasMusic) {
        await writeBrowserSession(session);
      }
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeBrowserSession(GoogleBrowserSession session) =>
      _storage.write(key: _kSession, value: jsonEncode(session.toJson()));

  Future<void> clearBrowserSession() async {
    await _storage.delete(key: _kSession);
    await _storage.delete(key: _kLegacyYtmAuth);
  }

  Future<BackupConfig> readBackupConfig() async {
    final raw = await _storage.read(key: _kBackupConfig);
    if (raw == null || raw.isEmpty) return const BackupConfig();
    try {
      return BackupConfig.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const BackupConfig();
    }
  }

  Future<void> writeBackupConfig(BackupConfig config) =>
      _storage.write(key: _kBackupConfig, value: jsonEncode(config.toJson()));
}
