import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/header_parser.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _clientIdCtrl = TextEditingController();
  final _clientSecretCtrl = TextEditingController();
  final _manualTokenCtrl = TextEditingController();
  final _projectIdCtrl = TextEditingController();
  final _ytmHeadersCtrl = TextEditingController();

  bool _busyGoogle = false;
  bool _busyFirebase = false;
  bool _busyYtm = false;
  String _googleStatus = '';
  String _firebaseStatus = '';
  String _ytmStatus = '';
  List<FirebaseProjectInfo> _discoveredProjects = const [];

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final store = ref.read(secureStoreProvider);
    _clientIdCtrl.text = await store.readOAuthClientId();
    _clientSecretCtrl.text = await store.readOAuthClientSecret();
    _projectIdCtrl.text = await store.readFirebaseProjectId();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _clientIdCtrl.dispose();
    _clientSecretCtrl.dispose();
    _manualTokenCtrl.dispose();
    _projectIdCtrl.dispose();
    _ytmHeadersCtrl.dispose();
    super.dispose();
  }

  Future<void> _importOAuthJson() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select Google OAuth JSON (client_secret_*.json)',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (files.isEmpty || files.first.path == null) return;
    try {
      final raw = await File(files.first.path!).readAsString();
      final decoded = jsonDecode(raw) as Map<String, Object?>;
      final section = (decoded['installed'] ?? decoded['web'] ?? decoded) as Map<String, Object?>;
      final id = (section['client_id'] as String?) ?? '';
      final secret = (section['client_secret'] as String?) ?? '';
      if (id.isEmpty) {
        throw const FormatException('Could not find "client_id" in that JSON file.');
      }
      _clientIdCtrl.text = id;
      _clientSecretCtrl.text = secret;
      final store = ref.read(secureStoreProvider);
      await store.writeOAuthClientId(id);
      if (secret.isNotEmpty) await store.writeOAuthClientSecret(secret);
      setState(() => _googleStatus = 'Imported OAuth config! Tap "Sign in with Google".');
    } catch (e) {
      setState(() => _googleStatus = 'Could not read JSON: $e');
    }
  }

  Future<void> _signInGoogle() async {
    if (_clientIdCtrl.text.trim().isEmpty) {
      setState(() => _googleStatus = 'Tap "Import JSON" (or enter Client ID below) first.');
      return;
    }
    setState(() {
      _busyGoogle = true;
      _googleStatus = 'Opening browser for Google sign-in...';
    });
    try {
      final creds = await ref.read(googleOAuthProvider).signInWithLoopback(
            clientId: _clientIdCtrl.text,
            clientSecret: _clientSecretCtrl.text,
          );
      await ref.read(accountProvider.notifier).reload();
      if (mounted) {
        setState(() => _googleStatus = 'Signed in${creds.email.isNotEmpty ? ' as ${creds.email}' : ''}.');
      }
    } catch (e) {
      if (mounted) setState(() => _googleStatus = '$e');
    } finally {
      if (mounted) setState(() => _busyGoogle = false);
    }
  }

  Future<void> _saveManualToken() async {
    setState(() => _busyGoogle = true);
    try {
      final creds = await ref.read(googleOAuthProvider).saveManualAccessToken(_manualTokenCtrl.text);
      _manualTokenCtrl.clear();
      await ref.read(accountProvider.notifier).reload();
      if (mounted) {
        setState(() => _googleStatus = 'Token saved${creds.email.isNotEmpty ? ' (${creds.email})' : ''}.');
      }
    } catch (e) {
      if (mounted) setState(() => _googleStatus = '$e');
    } finally {
      if (mounted) setState(() => _busyGoogle = false);
    }
  }

  Future<void> _discoverProjects() async {
    setState(() {
      _busyFirebase = true;
      _firebaseStatus = 'Scanning your Google account for projects...';
    });
    try {
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      final list = await ref.read(firestoreClientProvider).listFirebaseProjects(token);
      setState(() {
        _discoveredProjects = list;
        _firebaseStatus = list.isEmpty
            ? 'No projects yet — tap "Auto-Create Free DB".'
            : 'Tap any project below to use it.';
      });
    } catch (e) {
      setState(() => _firebaseStatus = 'Scan failed: $e');
    } finally {
      if (mounted) setState(() => _busyFirebase = false);
    }
  }

  Future<void> _selectProject(FirebaseProjectInfo info) async {
    setState(() {
      _busyFirebase = true;
      _firebaseStatus = 'Preparing "${info.projectId}"...';
    });
    try {
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      await ref.read(firestoreClientProvider).enableFirebaseAndFirestore(
            accessToken: token,
            projectId: info.projectId,
            enableFirebaseFirst: !info.isFirebaseEnabled,
            onStatus: (s) {
              if (mounted) setState(() => _firebaseStatus = s);
            },
          );
      _projectIdCtrl.text = info.projectId;
      await ref.read(accountProvider.notifier).setFirebaseProjectId(info.projectId);
      setState(() => _firebaseStatus = 'Connected to "${info.projectId}" (free tier).');
    } catch (e) {
      setState(() => _firebaseStatus = 'Setup failed: $e');
    } finally {
      if (mounted) setState(() => _busyFirebase = false);
    }
  }

  Future<void> _autoCreateFirebase() async {
    setState(() {
      _busyFirebase = true;
      _firebaseStatus = 'Creating a new TubeVault database...';
    });
    try {
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      final id = await ref.read(firestoreClientProvider).createTubeVaultProject(
            accessToken: token,
            onStatus: (s) {
              if (mounted) setState(() => _firebaseStatus = s);
            },
          );
      _projectIdCtrl.text = id;
      await ref.read(accountProvider.notifier).setFirebaseProjectId(id);
      setState(() => _firebaseStatus = 'Created & connected "$id" (free tier)!');
    } catch (e) {
      setState(() => _firebaseStatus = '$e');
    } finally {
      if (mounted) setState(() => _busyFirebase = false);
    }
  }

  Future<void> _openInAppYtmLogin() async {
    const channel = MethodChannel('dev.voidspace.tubevault/cookies');
    setState(() {
      _busyYtm = true;
      _ytmStatus = 'Opening YouTube Music sign-in...';
    });
    try {
      final raw = await channel.invokeMapMethod<String, Object?>(
        'launchYtmLogin',
        {'clearCookies': true},
      );
      if (raw == null) {
        setState(() => _ytmStatus = 'Sign-in cancelled.');
        return;
      }
      final cookie = (raw['cookie'] as String?) ?? '';
      if (cookie.isEmpty) {
        setState(() => _ytmStatus = 'No cookies captured.');
        return;
      }
      final auth = YtmBrowserAuth(
        cookie: cookie,
        authUser: ((raw['authUser'] as String?) ?? '0').trim().isEmpty
            ? '0'
            : (raw['authUser'] as String).trim(),
        origin: 'https://music.youtube.com',
        visitorId: (raw['visitorId'] as String?) ?? '',
        userAgent: ((raw['userAgent'] as String?) ?? '').isNotEmpty
            ? raw['userAgent'] as String
            : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:132.0) Gecko/20100101 Firefox/132.0',
      );
      setState(() => _ytmStatus = 'Verifying captured YouTube Music session...');
      final tracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(auth, limit: 25);
      await ref.read(accountProvider.notifier).saveYtmAuth(auth);
      ref.invalidate(cloudLibraryProvider);
      setState(() {
        _ytmStatus =
            'Connected! Found ${tracks.length}${tracks.length == 25 ? '+' : ''} uploaded track(s).';
      });
    } catch (e) {
      setState(() => _ytmStatus = 'Sign-in error: $e');
    } finally {
      if (mounted) setState(() => _busyYtm = false);
    }
  }

  Future<void> _pasteFromClipboardAndVerify() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = clip?.text?.trim() ?? '';
    if (raw.isEmpty) {
      setState(() => _ytmStatus = 'Clipboard is empty. Copy cURL/headers from PC first.');
      return;
    }
    _ytmHeadersCtrl.text = raw;
    await _saveYtmSession();
  }

  Future<void> _importBrowserJson() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select browser.json (ytmusicapi format)',
      type: FileType.custom,
      allowedExtensions: ['json', 'txt'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final raw = await File(files.first.path!).readAsString();
    _ytmHeadersCtrl.text = raw;
    await _saveYtmSession();
  }

  Future<void> _saveYtmSession() async {
    setState(() {
      _busyYtm = true;
      _ytmStatus = 'Verifying YouTube Music session...';
    });
    try {
      final auth = HeaderParser.parse(_ytmHeadersCtrl.text);
      final tracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(auth, limit: 25);
      await ref.read(accountProvider.notifier).saveYtmAuth(auth);
      _ytmHeadersCtrl.clear();
      ref.invalidate(cloudLibraryProvider);
      setState(() {
        _ytmStatus = 'Connected! Found ${tracks.length}${tracks.length == 25 ? '+' : ''} uploaded track(s).';
      });
    } catch (e) {
      setState(() => _ytmStatus = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busyYtm = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountProvider).value;
    final googleOk = account?.isGoogleConnected ?? false;
    final fbOk = account?.isFirebaseConfigured ?? false;
    final ytmOk = account?.isYtmConnected ?? false;
    final doneCount = (googleOk ? 1 : 0) + (fbOk ? 1 : 0) + (ytmOk ? 1 : 0);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Accounts & Setup')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Progress header
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Setup Progress',
                        style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      Text(
                        '$doneCount / 3 ready',
                        style: text.labelMedium?.copyWith(
                          color: doneCount == 3
                              ? TubeVaultTheme.statusOkColor(context)
                              : TubeVaultTheme.statusWarnColor(context),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: doneCount / 3.0),
                  const SizedBox(height: 8),
                  Text(
                    'Need only uploads? Skip straight to Step 3. '
                    'Want playlist backups too? Finish Steps 1 & 2.',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Step 1: Google Sign-In
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified_user_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('1. Google Account',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusPill(context, googleOk),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    googleOk
                        ? 'Signed in${account!.googleCreds!.email.isNotEmpty ? ' as ${account.googleCreds!.email}' : ''}.'
                        : _clientIdCtrl.text.trim().isNotEmpty
                            ? 'OAuth config is ready — tap Sign in with Google.'
                            : 'Download your free OAuth JSON once from Google Cloud Console, import it here, and tap Sign in.',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (_clientIdCtrl.text.trim().isEmpty)
                        OutlinedButton.icon(
                          onPressed: _busyGoogle ? null : _importOAuthJson,
                          icon: const Icon(Icons.file_open_outlined, size: 18),
                          label: const Text('Import OAuth JSON'),
                        ),
                      FilledButton.icon(
                        onPressed: _busyGoogle ? null : _signInGoogle,
                        icon: _busyGoogle
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.login_rounded, size: 18),
                        label: Text(googleOk ? 'Re-sign in' : 'Sign in with Google'),
                      ),
                      if (googleOk)
                        TextButton(
                          onPressed: () => ref.read(accountProvider.notifier).signOutGoogle(),
                          child: const Text('Sign out'),
                        ),
                    ],
                  ),
                  if (_googleStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_googleStatus, style: text.bodySmall),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 6),
                    title: Text('Advanced / enter manually', style: text.bodySmall),
                    children: [
                      TextField(
                        controller: _clientIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'OAuth 2.0 Client ID (Desktop app)',
                          hintText: '123456-xxxx.apps.googleusercontent.com',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _clientSecretCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Client Secret (optional)',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _manualTokenCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Or paste Bearer access token',
                          hintText: 'ya29.a0...',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busyGoogle ? null : _importOAuthJson,
                            icon: const Icon(Icons.file_open_outlined, size: 16),
                            label: const Text('Import JSON'),
                          ),
                          FilledButton.tonal(
                            onPressed: _busyGoogle ? null : _saveManualToken,
                            child: const Text('Use Token'),
                          ),
                          TextButton.icon(
                            onPressed: () => launchUrl(
                              Uri.parse('https://console.cloud.google.com/apis/credentials'),
                              mode: LaunchMode.externalApplication,
                            ),
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: const Text('Open Cloud Console'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Step 2: Free Cloud Database
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.storage_rounded),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('2. Free Cloud Database',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusPill(context, fbOk),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    fbOk
                        ? 'Connected to "${account!.firebaseProjectId}".'
                        : 'Saves playlists & 640×480 thumbnails on your own free Firebase Spark database (1 GiB, no credit card).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: (_busyFirebase || !googleOk) ? null : _autoCreateFirebase,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Auto-Create Free DB'),
                      ),
                      OutlinedButton.icon(
                        onPressed: (_busyFirebase || !googleOk) ? null : _discoverProjects,
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('Find My Projects'),
                      ),
                    ],
                  ),
                  if (_firebaseStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_firebaseStatus, style: text.bodySmall),
                  ],
                  if (_discoveredProjects.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ..._discoveredProjects.map(
                      (p) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(p.displayName),
                        subtitle: Text(
                          '${p.projectId} • ${p.isFirebaseEnabled ? 'Firebase active' : 'Will enable Firebase'}',
                        ),
                        trailing: TextButton(
                          onPressed: _busyFirebase ? null : () => _selectProject(p),
                          child: const Text('Use'),
                        ),
                      ),
                    ),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 6),
                    title: Text('Advanced / enter Project ID manually', style: text.bodySmall),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _projectIdCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Firebase Project ID',
                                hintText: 'tubevault-1234567',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: () => ref
                                .read(accountProvider.notifier)
                                .setFirebaseProjectId(_projectIdCtrl.text),
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Step 3: YT Music Upload Login
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cookie_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('3. YT Music Upload Login',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusPill(context, ytmOk),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    Platform.isAndroid
                        ? 'Tap "In-App Login" to sign into music.youtube.com once — TubeVault captures the session automatically and closes the login window. (Or paste cURL / import browser.json below.)'
                        : 'Done once on a computer: open music.youtube.com → F12 → Network → '
                            'filter "browse" → right-click → Copy as cURL, then paste here (or import browser.json).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (Platform.isAndroid)
                        FilledButton.icon(
                          onPressed: _busyYtm ? null : _openInAppYtmLogin,
                          icon: const Icon(Icons.login_rounded, size: 18),
                          label: const Text('In-App Login'),
                        ),
                      if (Platform.isAndroid)
                        OutlinedButton.icon(
                          onPressed: _busyYtm ? null : _pasteFromClipboardAndVerify,
                          icon: _busyYtm
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste & Verify'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: _busyYtm ? null : _pasteFromClipboardAndVerify,
                          icon: _busyYtm
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.content_paste_rounded, size: 18),
                          label: const Text('Paste & Verify'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busyYtm ? null : _importBrowserJson,
                        icon: const Icon(Icons.file_open_outlined, size: 18),
                        label: const Text('Import browser.json'),
                      ),
                      if (ytmOk)
                        TextButton(
                          onPressed: () => ref.read(accountProvider.notifier).clearYtmAuth(),
                          child: const Text('Disconnect'),
                        ),
                    ],
                  ),
                  if (_ytmStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_ytmStatus, style: text.bodySmall),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 6),
                    title: Text('Or paste text manually', style: text.bodySmall),
                    children: [
                      TextField(
                        controller: _ytmHeadersCtrl,
                        maxLines: 5,
                        minLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Headers, cURL, or browser.json',
                          alignLabelWithHint: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonal(
                          onPressed: _busyYtm ? null : _saveYtmSession,
                          child: const Text('Verify & Save'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusPill(BuildContext context, bool ok) {
    final color = ok
        ? TubeVaultTheme.statusOkColor(context)
        : TubeVaultTheme.statusWarnColor(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        ok ? 'Connected' : 'Pending',
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
