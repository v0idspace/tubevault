import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/archived_thumbnail.dart';
import 'video_detail_sheet.dart';

class PlaylistBrowserScreen extends ConsumerStatefulWidget {
  const PlaylistBrowserScreen({super.key, required this.playlist});

  final PlaylistSnapshot playlist;

  @override
  ConsumerState<PlaylistBrowserScreen> createState() => _PlaylistBrowserScreenState();
}

class _PlaylistBrowserScreenState extends ConsumerState<PlaylistBrowserScreen> {
  final _searchController = TextEditingController();
  bool _downedOnly = false;
  late Future<List<VideoSnapshot>> _videosFuture;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _videosFuture = ref.read(localDbProvider).getVideosForPlaylist(
            widget.playlist.playlistId,
            searchQuery: _searchController.text,
            downedOnly: _downedOnly,
          );
    });
  }

  Future<void> _syncNow({bool deepRefresh = false}) async {
    await ref.read(syncControllerProvider.notifier).syncOne(
          widget.playlist,
          deepRefresh: deepRefresh,
        );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(syncControllerProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.playlist.title),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Sync options',
            enabled: !sync.isRunning,
            onSelected: (v) {
              if (v == 'deep') _syncNow(deepRefresh: true);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'deep',
                child: Text('Deep refresh (re-fetch all stats & descriptions)'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: sync.isRunning ? null : _syncNow,
              icon: sync.isRunning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.sync_rounded, size: 18),
              label: const Text('Sync'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => _reload(),
                    decoration: InputDecoration(
                      hintText: 'Search title, channel, description...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      isDense: true,
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                _reload();
                              },
                              icon: const Icon(Icons.clear_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilterChip(
                  label: const Text('Downed'),
                  selected: _downedOnly,
                  selectedColor: TubeVaultTheme.downRed.withValues(alpha: 0.22),
                  onSelected: (v) {
                    _downedOnly = v;
                    _reload();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<VideoSnapshot>>(
              future: _videosFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final videos = snapshot.data ?? const [];
                if (videos.isEmpty) {
                  return Center(
                    child: Text(
                      _downedOnly
                          ? 'No downed videos in this playlist.'
                          : 'No archived videos yet. Tap Sync to archive this playlist.',
                      style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: videos.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final v = videos[i];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => VideoDetailSheet.show(context, v),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArchivedThumbnail(video: v, width: 112, height: 72),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      v.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${v.channelTitle}  •  ${Formatters.compactNumber(v.viewCount)} views'
                                      '${v.durationSeconds > 0 ? '  •  ${Formatters.durationFromSeconds(v.durationSeconds)}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                    ),
                                    if (v.isDown) ...[
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: TubeVaultTheme.downRed.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          v.status.label,
                                          style: text.labelSmall?.copyWith(
                                            color: TubeVaultTheme.downRed,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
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
