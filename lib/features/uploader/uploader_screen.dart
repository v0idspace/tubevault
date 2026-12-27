import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/formatters.dart';
import 'audio_converter.dart';
import 'ytm_upload_client.dart';

class UploaderScreen extends ConsumerWidget {
  const UploaderScreen({super.key, required this.onOpenAccounts});

  final VoidCallback onOpenAccounts;

  Future<void> _pickFiles(WidgetRef ref) async {
    final allowed = <String>{
      ...YtmUploadClient.supportedExtensions,
      ...AudioConverterService.convertibleExtensions,
    }.toList();
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select audio files for YouTube Music',
      type: FileType.custom,
      allowedExtensions: allowed,
    );
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isNotEmpty) {
      await ref.read(uploadQueueProvider.notifier).addPaths(paths);
    }
  }

  Future<void> _pickFolder(BuildContext context, WidgetRef ref) async {
    if (Platform.isAndroid) {
      try {
        final discovered = await ref.read(mediaScannerProvider).pickAndScanFolder();
        if (discovered == null) return;
        await ref.read(uploadQueueProvider.notifier).addDiscoveredItems(discovered);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Folder scan failed: $e')),
          );
        }
      }
      return;
    }

    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select music folder to upload',
    );
    if (uri == null) return;
    if (uri.scheme == 'file') {
      await ref.read(uploadQueueProvider.notifier).addPaths([uri.toFilePath()]);
    }
  }

  Future<void> _scanMusicLibrary(BuildContext context, WidgetRef ref) async {
    try {
      final discovered = await ref.read(mediaScannerProvider).scanMediaLibrary();
      await ref.read(uploadQueueProvider.notifier).addDiscoveredItems(discovered);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Library scan failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(uploadQueueProvider);
    final account = ref.watch(accountProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('YT Music Uploader'),
        actions: [
          if (queue.items.isNotEmpty && !queue.isRunning)
            IconButton(
              tooltip: 'Clear completed',
              onPressed: () => ref.read(uploadQueueProvider.notifier).clearCompleted(),
              icon: const Icon(Icons.cleaning_services_outlined),
            ),
          if (queue.items.isNotEmpty && !queue.isRunning)
            IconButton(
              tooltip: 'Clear queue',
              onPressed: () => ref.read(uploadQueueProvider.notifier).clearAll(),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          if (!(account?.isYtmConnected ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Card(
                child: ListTile(
                  leading: const Icon(Icons.cookie_outlined, color: TubeVaultTheme.warnAmber),
                  title: const Text('Connect YouTube Music browser session'),
                  subtitle: const Text(
                    'Google OAuth does not support music uploads — paste browser headers or cURL once.',
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: onOpenAccounts,
                    child: const Text('Connect'),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: queue.isRunning ? null : () => _pickFiles(ref),
                  icon: const Icon(Icons.audio_file_outlined),
                  label: const Text('Add Audio Files'),
                ),
                OutlinedButton.icon(
                  onPressed: queue.isRunning ? null : () => _pickFolder(context, ref),
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Scan Folder'),
                ),
                if (Platform.isAndroid)
                  OutlinedButton.icon(
                    onPressed: queue.isRunning ? null : () => _scanMusicLibrary(context, ref),
                    icon: const Icon(Icons.library_music_outlined),
                    label: const Text('Scan Music Library'),
                  ),
                if (!queue.isRunning)
                  FilledButton.icon(
                    onPressed: queue.items.isEmpty
                        ? null
                        : () => ref.read(uploadQueueProvider.notifier).startQueue(),
                    icon: const Icon(Icons.cloud_upload_rounded),
                    label: const Text('Start Upload'),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: () => ref.read(uploadQueueProvider.notifier).stopAfterCurrent(),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Stop After Current'),
                  ),
                FilterChip(
                  avatar: const Icon(Icons.transform_rounded, size: 16),
                  label: const Text('Auto-convert → 320k M4A'),
                  selected: queue.autoConvertToM4a,
                  onSelected: queue.isRunning
                      ? null
                      : (v) => ref.read(uploadQueueProvider.notifier).setAutoConvert(v),
                ),
              ],
            ),
          ),
          if (queue.statusMessage.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  queue.statusMessage,
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          Expanded(
            child: queue.items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.cloud_upload_outlined, size: 56, color: scheme.onSurfaceVariant),
                          const SizedBox(height: 16),
                          Text('Upload local songs to music.youtube.com', style: text.titleMedium),
                          const SizedBox(height: 8),
                          Text(
                            'Supported directly: MP3, M4A, FLAC, OGG, WMA (up to 300 MB).\n'
                            'WAV, AIFF, AAC, OPUS, AMR auto-convert to 320 kbps M4A.\n'
                            'Duplicates are skipped automatically via SHA-256.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: queue.items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final item = queue.items[i];
                      final color = switch (item.status) {
                        UploadStatus.succeeded => TubeVaultTheme.okGreen,
                        UploadStatus.skippedDuplicate => TubeVaultTheme.warnAmber,
                        UploadStatus.failed ||
                        UploadStatus.pausedAuth ||
                        UploadStatus.unsupported =>
                          TubeVaultTheme.downRed,
                        UploadStatus.converting => TubeVaultTheme.warnAmber,
                        UploadStatus.uploading => scheme.primary,
                        UploadStatus.queued => scheme.onSurfaceVariant,
                      };
                      final icon = switch (item.status) {
                        UploadStatus.succeeded => Icons.check_circle_rounded,
                        UploadStatus.skippedDuplicate => Icons.content_copy_rounded,
                        UploadStatus.failed ||
                        UploadStatus.pausedAuth ||
                        UploadStatus.unsupported =>
                          Icons.error_outline_rounded,
                        UploadStatus.converting => Icons.transform_rounded,
                        UploadStatus.uploading => Icons.cloud_upload_rounded,
                        UploadStatus.queued => Icons.schedule_rounded,
                      };

                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(icon, color: color, size: 22),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.displayTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                        ),
                                        Text(
                                          '${item.artist.isNotEmpty ? '${item.artist}  •  ' : ''}'
                                          '${Formatters.fileSize(item.sizeBytes)}  •  ${item.status.label}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (item.status == UploadStatus.uploading ||
                                  item.status == UploadStatus.converting) ...[
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: item.status == UploadStatus.uploading && item.progress > 0
                                      ? item.progress
                                      : null,
                                ),
                              ],
                              if (item.errorMessage.isNotEmpty &&
                                  item.status != UploadStatus.succeeded) ...[
                                const SizedBox(height: 4),
                                Text(
                                  item.errorMessage,
                                  style: text.bodySmall?.copyWith(color: color),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
