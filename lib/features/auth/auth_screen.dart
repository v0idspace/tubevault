import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/header_parser.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _headersCtrl = TextEditingController();
  final _driveHeadersCtrl = TextEditingController();
  bool _busyLogin = false;
  String _loginStatus = '';

  @override
  void dispose() {
    _headersCtrl.dispose();
    _driveHeadersCtrl.dispose();
    super.dispose();
  }

  Future<void> _openOneLogin() async {
    const channel = MethodChannel('dev.voidspace.tubevault/cookies');
    setState(() {
      _busyLogin = true;
      _loginStatus = 'Opening sign-in window...';
    });
    try {
      final hasSession = ref.read(accountProvider).value?.isConnected ?? false;
      final raw = await channel.invokeMapMethod<String, Object?>(
        'launchYtmLogin',
        {'clearCookies': !hasSession},
      );
      if (raw == null) {
        if (mounted) setState(() => _loginStatus = 'Sign-in cancelled.');
        return;
      }
      final musicCookie = (raw['cookie'] as String?) ?? '';
      if (musicCookie.isEmpty) {
        if (mounted) setState(() => _loginStatus = 'No cookies captured.');
        return;
      }
      final session = GoogleBrowserSession(
        musicCookie: musicCookie,
        youtubeCookie: (raw['youtubeCookie'] as String?) ?? '',
        driveCookie: (raw['driveCookie'] as String?) ?? '',
        driveApiKey: (raw['driveApiKey'] as String?) ?? '',
        ytmAuthUser: ((raw['authUser'] as String?) ?? '0').trim().isEmpty
            ? '0'
            : (raw['authUser'] as String).trim(),
        driveAuthUser: ((raw['driveAuthUser'] as String?) ?? '0').trim().isEmpty
            ? '0'
            : (raw['driveAuthUser'] as String).trim(),
        origin: 'https://music.youtube.com',
        visitorId: (raw['visitorId'] as String?) ?? '',
        userAgent: ((raw['userAgent'] as String?) ?? '').isNotEmpty
            ? raw['userAgent'] as String
            : GoogleBrowserSession.defaultUserAgent,
        capturedAt: DateTime.now().toUtc(),
      );

      if (mounted) setState(() => _loginStatus = 'Verifying session...');
      final tracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(session, limit: 10);
      await ref.read(accountProvider.notifier).saveSession(session);
      if (mounted) {
        setState(() {
          _loginStatus = session.hasDrive
              ? 'Connected Playlists, YouTube Music (${tracks.length}${tracks.length == 10 ? '+' : ''} uploads), and Drive.'
              : 'Connected Playlists & YouTube Music (${tracks.length}${tracks.length == 10 ? '+' : ''} uploads). Drive cookie was skipped.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loginStatus = 'Sign-in error: $e');
    } finally {
      if (mounted) setState(() => _busyLogin = false);
    }
  }

  Future<void> _pasteHeadersAndVerify() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = clip?.text?.trim() ?? '';
    if (raw.isEmpty) {
      setState(() => _loginStatus = 'Clipboard is empty. Copy cURL/headers from DevTools first.');
      return;
    }
    _headersCtrl.text = raw;
    await _saveManualHeaders();
  }

  Future<void> _importBrowserJson() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select browser.json',
      type: FileType.custom,
      allowedExtensions: ['json', 'txt'],
    );
    if (files.isEmpty || files.first.path == null) return;
    _headersCtrl.text = await File(files.first.path!).readAsString();
    await _saveManualHeaders();
  }

  Future<void> _saveManualHeaders() async {
    setState(() {
      _busyLogin = true;
      _loginStatus = 'Verifying pasted session...';
    });
    try {
      var parsed = HeaderParser.parse(_headersCtrl.text);
      final existing = ref.read(accountProvider).value?.session;
      if (existing != null && !parsed.hasDrive && existing.hasDrive) {
        parsed = parsed.copyWith(
          driveCookie: existing.driveCookie,
          driveAuthUser: existing.driveAuthUser,
        );
      }
      if (parsed.hasMusic) {
        await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(parsed, limit: 10);
      } else if (parsed.hasYoutube) {
        await ref.read(innertubeClientProvider).fetchMyPlaylists(parsed);
      }
      await ref.read(accountProvider.notifier).saveSession(parsed);
      _headersCtrl.clear();
      if (mounted) setState(() => _loginStatus = 'Session connected and verified.');
    } catch (e) {
      if (mounted) setState(() => _loginStatus = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busyLogin = false);
    }
  }

  Future<void> _attachDriveHeaders() async {
    final existing = ref.read(accountProvider).value?.session;
    if (existing == null) {
      setState(() => _loginStatus = 'Connect your YouTube session first.');
      return;
    }
    try {
      final updated = HeaderParser.attachDriveHeaders(existing, _driveHeadersCtrl.text);
      await ref.read(accountProvider.notifier).saveSession(updated);
      _driveHeadersCtrl.clear();
      if (mounted) setState(() => _loginStatus = 'Attached Google Drive headers.');
    } catch (e) {
      if (mounted) setState(() => _loginStatus = 'Drive header error: $e');
    }
  }

  Future<void> _importArchiveZip() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select tubevault-archive.tvault.zip',
      type: FileType.custom,
      allowedExtensions: ['zip', 'tvault'],
    );
    if (files.isEmpty || files.first.path == null) return;
    await ref.read(archiveControllerProvider.notifier).importArchiveFile(files.first.path!);
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).value;
    final archive = ref.watch(archiveControllerProvider);
    final cfg = archive.config;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Account & Backup')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Card 1: Single Unified Login
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_circle_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '1. Google / YouTube (One Login)',
                          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    Platform.isAndroid
                        ? 'Sign in once — no Google Cloud project, no OAuth JSON, no Firebase, no 100-user cap.'
                        : 'Copy a /browse request as cURL from music.youtube.com or youtube.com DevTools (or import browser.json).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _serviceChip(context, 'Playlists', account?.hasYoutube ?? false),
                      _serviceChip(context, 'YT Music', account?.hasMusic ?? false),
                      _serviceChip(context, 'Drive', account?.hasDrive ?? false),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (Platform.isAndroid)
                        FilledButton.icon(
                          onPressed: _busyLogin ? null : _openOneLogin,
                          icon: _busyLogin
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.login_rounded, size: 18),
                          label: Text((account?.isConnected ?? false) ? 'Re-sign in' : 'In-App Login'),
                        ),
                      if (Platform.isAndroid)
                        OutlinedButton.icon(
                          onPressed: _busyLogin ? null : _pasteHeadersAndVerify,
                          icon: const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste & Verify'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: _busyLogin ? null : _pasteHeadersAndVerify,
                          icon: _busyLogin
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste & Verify'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busyLogin ? null : _importBrowserJson,
                        icon: const Icon(Icons.file_open_outlined, size: 18),
                        label: const Text('Import browser.json'),
                      ),
                      if (account?.isConnected ?? false)
                        TextButton(
                          onPressed: () => ref.read(accountProvider.notifier).signOut(),
                          child: const Text('Sign out'),
                        ),
                    ],
                  ),
                  if (_loginStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_loginStatus, style: text.bodySmall),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 6),
                    title: Text('Manual headers / Drive cookies (desktop)', style: text.bodySmall),
                    children: [
                      TextField(
                        controller: _headersCtrl,
                        maxLines: 4,
                        minLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'YouTube / YT Music headers, cURL, or browser.json',
                          alignLabelWithHint: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonal(
                          onPressed: _busyLogin ? null : _saveManualHeaders,
                          child: const Text('Save YouTube Session'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _driveHeadersCtrl,
                        maxLines: 3,
                        minLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Optional: drive.google.com cURL/headers',
                          alignLabelWithHint: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: _attachDriveHeaders,
                          child: const Text('Attach Drive Cookies'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Card 2: Portable Local .tvault.zip & Google Drive Sync
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.folder_zip_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '2. Archive & Google Drive Backup',
                          style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    cfg.localArchivePath.isNotEmpty
                        ? '${cfg.localArchivePath}\n${Formatters.fileSize(cfg.localArchiveSizeBytes)} • Updated ${Formatters.relativeTime(cfg.localUpdatedAt)}'
                        : 'Single rolling tubevault-archive.tvault.zip saved in Downloads/TubeVault/ (no Firebase needed).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  if (cfg.driveLastSyncedAt != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Drive synced ${Formatters.relativeTime(cfg.driveLastSyncedAt)}',
                      style: text.bodySmall?.copyWith(color: TubeVaultTheme.statusOkColor(context)),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: archive.isBusy
                            ? null
                            : () => ref.read(archiveControllerProvider.notifier).rebuildLocalArchive(force: true),
                        icon: const Icon(Icons.archive_outlined, size: 18),
                        label: const Text('Rebuild Zip'),
                      ),
                      OutlinedButton.icon(
                        onPressed: archive.isBusy ? null : _importArchiveZip,
                        icon: const Icon(Icons.unarchive_outlined, size: 18),
                        label: const Text('Import & Merge'),
                      ),
                      OutlinedButton.icon(
                        onPressed: archive.isBusy
                            ? null
                            : () => ref.read(archiveControllerProvider.notifier).shareArchive(),
                        icon: const Icon(Icons.share_outlined, size: 18),
                        label: Text(Platform.isWindows ? 'Show in Folder' : 'Share Zip'),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-sync archive to Google Drive'),
                    subtitle: const Text('Experimental backend sync (TubeVault/tubevault-archive.tvault.zip)'),
                    value: cfg.driveSyncEnabled,
                    onChanged: (v) => ref.read(archiveControllerProvider.notifier).setDriveSyncEnabled(v),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: (archive.isBusy || !(account?.hasDrive ?? false))
                            ? null
                            : () => ref.read(archiveControllerProvider.notifier).syncDriveNow(),
                        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                        label: const Text('Sync Drive Now'),
                      ),
                      OutlinedButton.icon(
                        onPressed: (archive.isBusy || !(account?.hasDrive ?? false))
                            ? null
                            : () => ref.read(archiveControllerProvider.notifier).restoreFromDrive(),
                        icon: const Icon(Icons.cloud_download_outlined, size: 18),
                        label: const Text('Restore from Drive'),
                      ),
                    ],
                  ),
                  if (archive.isBusy) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: archive.progress > 0 ? archive.progress : null),
                  ],
                  if (archive.statusMessage.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      archive.statusMessage,
                      style: text.bodySmall?.copyWith(fontWeight: FontWeight.w500),
                    ),
                  ],
                  if (archive.error != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      archive.error!,
                      style: text.bodySmall?.copyWith(color: TubeVaultTheme.downRed),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _serviceChip(BuildContext context, String label, bool ok) {
    final color = ok
        ? TubeVaultTheme.statusOkColor(context)
        : TubeVaultTheme.statusWarnColor(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.pending_outlined, size: 13, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}
