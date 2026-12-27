import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../core/models/models.dart';

class CloudLibraryScreen extends ConsumerWidget {
  const CloudLibraryScreen({super.key, required this.onOpenAccounts});

  final VoidCallback onOpenAccounts;

  Future<void> _deleteTrack(
    BuildContext context,
    WidgetRef ref,
    CloudUploadedTrack track,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete uploaded song?'),
        content: Text('Remove "${track.title}" from your YouTube Music cloud library?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final auth = await ref.read(secureStoreProvider).readBrowserSession();
      if (auth == null || !auth.hasMusic) return;
      await ref.read(ytmLibraryClientProvider).deleteUploadedTrack(auth, track.entityId);
      ref.invalidate(cloudLibraryProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted "${track.title}".')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    final cloudAsync = ref.watch(cloudLibraryProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloud Uploads'),
        actions: [
          IconButton(
            tooltip: 'Refresh cloud library',
            onPressed: () => ref.invalidate(cloudLibraryProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: !(account?.hasMusic ?? false)
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 52, color: scheme.onSurfaceVariant),
                    const SizedBox(height: 16),
                    Text('Connect YouTube Music first', style: text.titleMedium),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: onOpenAccounts,
                      child: const Text('Open Accounts'),
                    ),
                  ],
                ),
              ),
            )
          : cloudAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Could not load uploaded library:\n$e', textAlign: TextAlign.center),
                ),
              ),
              data: (tracks) {
                if (tracks.isEmpty) {
                  return Center(
                    child: Text(
                      'No uploaded songs found in your YouTube Music library.',
                      style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: tracks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final t = tracks[i];
                    return Card(
                      child: ListTile(
                        leading: t.thumbnailUrl.isNotEmpty
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  t.thumbnailUrl,
                                  width: 48,
                                  height: 48,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const Icon(Icons.music_note_rounded),
                                ),
                              )
                            : const Icon(Icons.music_note_rounded),
                        title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            if (t.artist.isNotEmpty) t.artist,
                            if (t.album.isNotEmpty) t.album,
                            if (t.duration.isNotEmpty) t.duration,
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: t.entityId.isNotEmpty
                            ? IconButton(
                                tooltip: 'Delete from YouTube Music',
                                onPressed: () => _deleteTrack(context, ref, t),
                                icon: const Icon(Icons.delete_outline_rounded),
                              )
                            : null,
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}
