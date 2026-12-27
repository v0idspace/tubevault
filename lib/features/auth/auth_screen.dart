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

  Future<void> _signInGoogle() async {
    setState(() => _busyGoogle = true);
    try {
      final creds = await ref.read(googleOAuthProvider).signInWithLoopback(
            clientId: _clientIdCtrl.text,
            clientSecret: _clientSecretCtrl.text,
          );
      await ref.read(accountProvider.notifier).reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Signed in as ${creds.email.isNotEmpty ? creds.email : 'Google account'}.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Token saved${creds.email.isNotEmpty ? ' (${creds.email})' : ''}.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busyGoogle = false);
    }
  }

  Future<void> _discoverProjects() async {
    setState(() {
      _busyFirebase = true;
      _firebaseStatus = 'Scanning your Google account for Firebase/Cloud projects...';
    });
    try {
      final token = await ref.read(googleOAuthProvider).getValidAccessToken();
      final list = await ref.read(firestoreClientProvider).listFirebaseProjects(token);
      setState(() {
        _discoveredProjects = list;
        _firebaseStatus = list.isEmpty
            ? 'No projects found. Tap "Auto-Create Firebase DB" below.'
            : 'Found ${list.length} project(s). Tap one to connect.';
      });
    } catch (e) {
      setState(() => _firebaseStatus = 'Discovery failed: $e');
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
      setState(() => _firebaseStatus = 'Connected to "${info.projectId}" (Spark Firestore ready).');
    } catch (e) {
      setState(() => _firebaseStatus = 'Setup failed: $e');
    } finally {
      if (mounted) setState(() => _busyFirebase = false);
    }
  }

  Future<void> _autoCreateFirebase() async {
    setState(() {
      _busyFirebase = true;
      _firebaseStatus = 'Creating a new TubeVault Firebase project...';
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
      setState(() => _firebaseStatus = 'Created and connected "$id" (free Spark Firestore)!');
    } catch (e) {
      setState(() => _firebaseStatus = '$e');
    } finally {
      if (mounted) setState(() => _busyFirebase = false);
    }
  }

  Future<void> _saveYtmSession() async {
    setState(() {
      _busyYtm = true;
      _ytmStatus = 'Parsing & verifying YouTube Music session...';
    });
    try {
      final auth = HeaderParser.parse(_ytmHeadersCtrl.text);
      final tracks = await ref.read(ytmLibraryClientProvider).fetchUploadedSongs(auth, limit: 25);
      await ref.read(accountProvider.notifier).saveYtmAuth(auth);
      _ytmHeadersCtrl.clear();
      ref.invalidate(cloudLibraryProvider);
      setState(() {
        _ytmStatus = 'Connected! Verified access (${tracks.length}${tracks.length == 25 ? '+' : ''} uploaded tracks found).';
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
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Accounts & Setup')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Google OAuth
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
                        child: Text('1. Google OAuth (YouTube + Firestore)',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusDot(account?.isGoogleConnected ?? false),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    account?.isGoogleConnected == true
                        ? 'Signed in${account!.googleCreds!.email.isNotEmpty ? ' as ${account.googleCreds!.email}' : ''}.'
                        : 'Uses your system browser + loopback PKCE (no WebView).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _clientIdCtrl,
                    decoration: const InputDecoration(
                      labelText: 'OAuth 2.0 Client ID (Desktop app)',
                      hintText: '123456-xxxx.apps.googleusercontent.com',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _clientSecretCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'OAuth Client Secret (if required by Google)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busyGoogle ? null : _signInGoogle,
                        icon: _busyGoogle
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.login_rounded),
                        label: Text(account?.isGoogleConnected == true ? 'Re-authenticate' : 'Sign in with Google'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse('https://console.cloud.google.com/apis/credentials'),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Cloud Console'),
                      ),
                      if (account?.isGoogleConnected == true)
                        TextButton(
                          onPressed: () => ref.read(accountProvider.notifier).signOutGoogle(),
                          child: const Text('Sign out'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('Or paste an OAuth access token manually', style: text.bodySmall),
                    children: [
                      TextField(
                        controller: _manualTokenCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Bearer access token',
                          hintText: 'ya29.a0...',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonal(
                          onPressed: _busyGoogle ? null : _saveManualToken,
                          child: const Text('Use Token'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 2. Firebase Firestore (User's own Spark DB)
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
                        child: Text('2. Your Firebase Firestore (Free Spark Tier)',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusDot(account?.isFirebaseConfigured ?? false),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Stores metadata + embedded 640×480 JPEG thumbnails as binary bytesValue (1 GiB free, no credit card).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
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
                        onPressed: () =>
                            ref.read(accountProvider.notifier).setFirebaseProjectId(_projectIdCtrl.text),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: (_busyFirebase || !(account?.isGoogleConnected ?? false))
                            ? null
                            : _autoCreateFirebase,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Auto-Create Firebase DB'),
                      ),
                      OutlinedButton.icon(
                        onPressed: (_busyFirebase || !(account?.isGoogleConnected ?? false))
                            ? null
                            : _discoverProjects,
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('Find My Projects'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse('https://console.firebase.google.com/'),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Firebase Console'),
                      ),
                    ],
                  ),
                  if (_firebaseStatus.isNotEmpty) ...[
                    const SizedBox(height: 10),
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
                          '${p.projectId} • ${p.isFirebaseEnabled ? 'Firebase active' : 'GCP project (will enable Firebase)'}',
                        ),
                        trailing: TextButton(
                          onPressed: _busyFirebase ? null : () => _selectProject(p),
                          child: const Text('Use'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 3. YouTube Music Browser Auth (for Uploads)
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
                        child: Text('3. YT Music Session (For Uploads)',
                            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      _statusDot(account?.isYtmConnected ?? false),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Open music.youtube.com → DevTools (F12) → Network → filter "browse" → right-click → Copy as cURL or Copy Request Headers (browser.json also supported).',
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse('https://music.youtube.com/'),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Open YT Music'),
                      ),
                      if (account?.isYtmConnected == true)
                        TextButton(
                          onPressed: () => ref.read(accountProvider.notifier).clearYtmAuth(),
                          child: const Text('Disconnect'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _ytmHeadersCtrl,
                    maxLines: 5,
                    minLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Paste headers, cURL, or browser.json',
                      hintText: 'curl \'https://music.youtube.com/youtubei/v1/browse?...\' -H \'cookie: ...\'',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busyYtm ? null : _saveYtmSession,
                    icon: _busyYtm
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_rounded),
                    label: const Text('Verify & Save Session'),
                  ),
                  if (_ytmStatus.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_ytmStatus, style: text.bodySmall),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusDot(bool ok) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: (ok ? TubeVaultTheme.okGreen : TubeVaultTheme.warnAmber).withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          ok ? 'Connected' : 'Not set',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: ok ? TubeVaultTheme.okGreen : TubeVaultTheme.warnAmber,
          ),
        ),
      );
}
