import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import 'innertube_playlist_client.dart';
import 'playlist_browser_screen.dart';

class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key, required this.onOpenAccounts});

  final VoidCallback onOpenAccounts;

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  bool _importing = false;

  Future<void> _fetchMyPlaylists() async {
    setState(() => _importing = true);
    try {
      final session = await ref.read(secureStoreProvider).readBrowserSession();
      if (session == null || !session.hasYoutube) {
        throw StateError('Sign in once in Accounts first.');
      }
      final remote = await ref.read(innertubeClientProvider).fetchMyPlaylists(session);
      final db = ref.read(localDbProvider);
      for (final pl in remote) {
        final existing = await db.getPlaylist(pl.playlistId);
        await db.upsertPlaylist(
          existing == null
              ? pl
              : existing.copyWith(
                  title: pl.title,
                  description: pl.description.isNotEmpty ? pl.description : existing.description,
                  itemCount: pl.itemCount > 0 ? pl.itemCount : existing.itemCount,
                ),
        );
      }
      ref.invalidate(playlistsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Loaded ${remote.length} playlist(s) from YouTube.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _addPlaylistByUrl() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _AddPlaylistDialog(),
    );
    if (raw == null || raw.trim().isEmpty) return;
    final id = InnertubePlaylistClient.normalizePlaylistId(raw);
    if (id.isEmpty) return;

    setState(() => _importing = true);
    try {
      final session = await ref.read(secureStoreProvider).readBrowserSession();
      if (session == null || !session.hasYoutube) {
        throw StateError('Sign in once in Accounts first.');
      }
      final pl = await ref.read(innertubeClientProvider).fetchPlaylistById(session, id);
      await ref.read(localDbProvider).upsertPlaylist(pl);
      ref.invalidate(playlistsProvider);
      if (mounted) {
        await ref.read(syncControllerProvider.notifier).syncOne(pl);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlistsAsync = ref.watch(playlistsProvider);
    final sync = ref.watch(syncControllerProvider);
    final archive = ref.watch(archiveControllerProvider);
    final account = ref.watch(accountProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Playlists'),
        actions: [
          IconButton(
            tooltip: 'Add playlist by URL or ID',
            onPressed: _importing ? null : _addPlaylistByUrl,
            icon: const Icon(Icons.playlist_add_rounded),
          ),
          IconButton(
            tooltip: 'Load my YouTube playlists',
            onPressed: _importing ? null : _fetchMyPlaylists,
            icon: _importing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.cloud_download_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: sync.isRunning
                  ? null
                  : () => ref.read(syncControllerProvider.notifier).syncAll(),
              icon: sync.isRunning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.sync_rounded, size: 18),
              label: const Text('Sync Now'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!(account?.hasYoutube ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Card(
                child: ListTile(
                  leading: Icon(
                    Icons.account_circle_outlined,
                    color: TubeVaultTheme.statusWarnColor(context),
                  ),
                  title: const Text('Sign in once to archive playlists'),
                  subtitle: const Text('Same login powers Playlists, YT Music, and Drive backup.'),
                  trailing: FilledButton.tonal(
                    onPressed: widget.onOpenAccounts,
                    child: const Text('Sign In'),
                  ),
                ),
              ),
            ),
          if (archive.config.localArchiveSizeBytes > 0 || archive.isBusy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      Icon(
                        archive.isBusy ? Icons.sync_rounded : Icons.folder_zip_outlined,
                        size: 16,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          archive.isBusy
                              ? archive.statusMessage
                              : 'Archive: ${Formatters.fileSize(archive.config.localArchiveSizeBytes)}'
                                  '${archive.config.driveLastSyncedAt != null ? ' • Drive ${Formatters.relativeTime(archive.config.driveLastSyncedAt)}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      TextButton(
                        onPressed: widget.onOpenAccounts,
                        child: const Text('Manage'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (sync.isRunning || sync.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              sync.error ?? '${sync.playlistTitle} — ${sync.stage}',
                              style: text.bodyMedium?.copyWith(
                                color: sync.error != null ? TubeVaultTheme.downRed : null,
                              ),
                            ),
                          ),
                          if (sync.error != null)
                            IconButton(
                              onPressed: () => ref.read(syncControllerProvider.notifier).clearError(),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                        ],
                      ),
                      if (sync.isRunning) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: sync.total > 0 ? sync.fraction : null),
                        if (sync.total > 0) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${sync.current} / ${sync.total}',
                            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: playlistsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (playlists) {
                if (playlists.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.library_music_outlined, size: 56, color: scheme.onSurfaceVariant),
                          const SizedBox(height: 16),
                          Text('No archived playlists yet', style: text.titleMedium),
                          const SizedBox(height: 8),
                          Text(
                            'Load playlists from your YouTube account or add one by URL/ID to archive metadata and 640×480 thumbnails locally into tubevault-archive.tvault.zip.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 20),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: _importing ? null : _fetchMyPlaylists,
                                icon: const Icon(Icons.cloud_download_outlined),
                                label: const Text('Load My Playlists'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _importing ? null : _addPlaylistByUrl,
                                icon: const Icon(Icons.playlist_add_rounded),
                                label: const Text('Add by URL'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: playlists.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final pl = playlists[idx];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlaylistBrowserScreen(playlist: pl),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(Icons.queue_music_rounded, color: scheme.onPrimaryContainer),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pl.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${pl.itemCount} videos  •  Synced ${Formatters.relativeTime(pl.lastSyncedAt)}',
                                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                              if (pl.downedCount > 0) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: TubeVaultTheme.downRed.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '${pl.downedCount} down',
                                    style: text.labelSmall?.copyWith(
                                      color: TubeVaultTheme.downRed,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              IconButton(
                                tooltip: 'Sync this playlist',
                                onPressed: sync.isRunning
                                    ? null
                                    : () => ref.read(syncControllerProvider.notifier).syncOne(pl),
                                icon: const Icon(Icons.sync_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AddPlaylistDialog extends StatefulWidget {
  const _AddPlaylistDialog();

  @override
  State<_AddPlaylistDialog> createState() => _AddPlaylistDialogState();
}

class _AddPlaylistDialogState extends State<_AddPlaylistDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add YouTube Playlist'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Playlist URL or ID',
          hintText: 'https://youtube.com/playlist?list=PL... or LL',
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Add')),
      ],
    );
  }
}
