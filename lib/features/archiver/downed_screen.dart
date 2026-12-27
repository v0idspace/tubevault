import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/archived_thumbnail.dart';
import 'video_detail_sheet.dart';

class DownedScreen extends ConsumerWidget {
  const DownedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downedAsync = ref.watch(allDownedVideosProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Downed Videos'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(allDownedVideosProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              onChanged: (v) => ref.read(downedQueryProvider.notifier).set(v),
              decoration: const InputDecoration(
                hintText: 'Search deleted / copyright-struck songs...',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: downedAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (videos) {
                if (videos.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.verified_outlined,
                            size: 56,
                            color: TubeVaultTheme.statusOkColor(context),
                          ),
                          const SizedBox(height: 16),
                          Text('All archived videos look healthy', style: text.titleMedium),
                          const SizedBox(height: 8),
                          Text(
                            'When a video is deleted, copyright-struck, made private, or removed from a playlist, its original title, description, URL, and 640×480 thumbnail will appear right here.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: videos.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final v = videos[i];
                    final query = '${v.title} ${v.channelTitle}'.trim();
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => VideoDetailSheet.show(context, v),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArchivedThumbnail(video: v, width: 112, height: 76),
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
                                      '${v.status.label}  •  Downed ${Formatters.shortDate(v.downedAt)}',
                                      style: text.bodySmall?.copyWith(color: TubeVaultTheme.downRed),
                                    ),
                                    if (v.description.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        v.description,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Search reupload on YouTube',
                                onPressed: () => launchUrl(
                                  Uri.https('www.youtube.com', '/results', {'search_query': query}),
                                  mode: LaunchMode.externalApplication,
                                ),
                                icon: const Icon(Icons.search_rounded),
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
