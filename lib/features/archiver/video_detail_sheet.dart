import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/archived_thumbnail.dart';

class VideoDetailSheet extends StatelessWidget {
  const VideoDetailSheet({super.key, required this.video});

  final VideoSnapshot video;

  static Future<void> show(BuildContext context, VideoSnapshot video) => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => VideoDetailSheet(video: video),
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final searchQuery = '${video.title} ${video.channelTitle}'.trim();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.95,
      minChildSize: 0.45,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        children: [
          Center(
            child: ArchivedThumbnail(
              video: video,
              width: 320,
              height: 200,
              borderRadius: 14,
            ),
          ),
          const SizedBox(height: 16),
          if (video.isDown)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: TubeVaultTheme.downRed.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: TubeVaultTheme.downRed.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: TubeVaultTheme.downRed, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${video.status.label} • ${video.statusReason}'
                      '${video.downedAt != null ? ' (${Formatters.shortDate(video.downedAt)})' : ''}',
                      style: text.bodySmall?.copyWith(color: TubeVaultTheme.downRed),
                    ),
                  ),
                ],
              ),
            ),
          SelectableText(
            video.title,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            video.channelTitle.isNotEmpty ? video.channelTitle : 'Unknown channel',
            style: text.bodyMedium?.copyWith(color: scheme.primary),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _statChip(Icons.visibility_outlined, '${Formatters.compactNumber(video.viewCount)} views'),
              if (video.likeCount > 0)
                _statChip(Icons.thumb_up_outlined, '${Formatters.compactNumber(video.likeCount)} likes'),
              if (video.durationSeconds > 0)
                _statChip(Icons.schedule_outlined, Formatters.durationFromSeconds(video.durationSeconds)),
              _statChip(Icons.calendar_today_outlined, 'Published ${Formatters.shortDate(video.publishedAt)}'),
              if (video.thumbnailBytes > 0)
                _statChip(
                  Icons.image_outlined,
                  '${video.thumbnailWidth}×${video.thumbnailHeight} (${Formatters.fileSize(video.thumbnailBytes)})',
                ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => launchUrl(
                  Uri.https('www.youtube.com', '/results', {'search_query': searchQuery}),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.search_rounded),
                label: const Text('Find on YouTube'),
              ),
              OutlinedButton.icon(
                onPressed: () => launchUrl(
                  Uri.https('www.google.com', '/search', {'q': searchQuery}),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.travel_explore_rounded),
                label: const Text('Search Web'),
              ),
              OutlinedButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse(video.videoUrl),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Original URL'),
              ),
              IconButton.outlined(
                tooltip: 'Copy title & link',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: '${video.title}\n${video.videoUrl}'));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied title and URL.')),
                  );
                },
                icon: const Icon(Icons.copy_rounded),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text('Archived Description', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: video.description));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied description.')),
                  );
                },
                icon: const Icon(Icons.content_copy_rounded, size: 16),
                label: const Text('Copy'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: SelectableText(
              video.description.isNotEmpty ? video.description : 'No description captured.',
              style: text.bodyMedium?.copyWith(height: 1.45),
            ),
          ),
          if (video.tags.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('Tags', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: video.tags.take(20).map((t) => Chip(label: Text(t))).toList(),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'First archived: ${Formatters.shortDate(video.firstSeenAt)}  •  '
            'Last checked: ${Formatters.relativeTime(video.lastCheckedAt)}',
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _statChip(IconData icon, String label) => Chip(
        avatar: Icon(icon, size: 16),
        label: Text(label),
        visualDensity: VisualDensity.compact,
      );
}
