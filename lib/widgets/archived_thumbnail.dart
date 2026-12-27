import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../app/providers.dart';
import '../core/models/models.dart';

class ArchivedThumbnail extends ConsumerWidget {
  const ArchivedThumbnail({
    super.key,
    required this.video,
    this.width = 112,
    this.height = 68,
    this.borderRadius = 10,
  });

  final VideoSnapshot video;
  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final asyncBytes = ref.watch(
      thumbnailLoaderProvider((
        playlistId: video.playlistId,
        videoId: video.videoId,
        sha256: video.thumbnailSha256,
      )),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Container(
        width: width,
        height: height,
        color: scheme.surfaceContainerHigh,
        child: asyncBytes.when(
          data: (bytes) {
            if (bytes == null || bytes.isEmpty) {
              return Icon(
                video.isDown ? Icons.broken_image_outlined : Icons.music_note_rounded,
                color: scheme.onSurfaceVariant,
              );
            }
            return Image.memory(
              bytes,
              fit: BoxFit.cover,
              width: width,
              height: height,
              gaplessPlayback: true,
            );
          },
          loading: () => const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          error: (_, _) => Icon(
            Icons.image_not_supported_outlined,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
