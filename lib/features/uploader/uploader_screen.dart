import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/models.dart';
import '../../core/utils/formatters.dart';
import 'audio_converter.dart';
import 'ytm_upload_client.dart';

class UploaderScreen extends ConsumerStatefulWidget {
  const UploaderScreen({super.key, required this.onOpenAccounts});

  final VoidCallback onOpenAccounts;

  @override
  ConsumerState<UploaderScreen> createState() => _UploaderScreenState();
}

class _UploaderScreenState extends ConsumerState<UploaderScreen> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  // Exact fixed height per queue row (78px card + 6px bottom gap) so auto-scroll
  // is pixel-accurate at song #1 AND song #3,500!
  static const double _rowExtent = 84.0;

  bool _followActive = true;
  bool _hideCompleted = false;
  int _lastFollowedIndex = -1;

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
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

  Future<void> _pickFolder() async {
    if (Platform.isAndroid) {
      try {
        final discovered = await ref.read(mediaScannerProvider).pickAndScanFolder();
        if (discovered == null) return;
        await ref.read(uploadQueueProvider.notifier).addDiscoveredItems(discovered);
      } catch (e) {
        if (mounted) {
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

  Future<void> _scanMusicLibrary() async {
    try {
      final discovered = await ref.read(mediaScannerProvider).scanMediaLibrary();
      await ref.read(uploadQueueProvider.notifier).addDiscoveredItems(discovered);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Library scan failed: $e')),
        );
      }
    }
  }

  void _scrollToListPosition(int visibleIdx) {
    if (!_scrollController.hasClients || visibleIdx < 0) return;
    final pos = _scrollController.position;
    final itemTop = visibleIdx * _rowExtent;
    final itemBottom = itemTop + _rowExtent;
    // Skip scrolling if the active song is already comfortably visible on screen.
    if (itemTop >= pos.pixels + 12 && itemBottom <= pos.pixels + pos.viewportDimension - 12) {
      return;
    }
    final target = (itemTop - (pos.viewportDimension - _rowExtent) / 2)
        .clamp(0.0, pos.maxScrollExtent);
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<List<CloudUploadedTrack>>>(cloudLibraryProvider, (_, next) {
      final tracks = next.value;
      if (tracks != null && tracks.isNotEmpty) {
        ref.read(uploadQueueProvider.notifier).applyCloudTracks(tracks);
      }
    });
    final queue = ref.watch(uploadQueueProvider);
    final account = ref.watch(accountProvider).value;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final query = _searchController.text.trim().toLowerCase();

    final visibleIndices = <int>[];
    for (var i = 0; i < queue.items.length; i++) {
      final item = queue.items[i];
      if (_hideCompleted &&
          (item.status == UploadStatus.succeeded ||
              item.status == UploadStatus.skippedDuplicate ||
              (item.inCloudLibrary && !item.selected))) {
        continue;
      }
      if (query.isNotEmpty) {
        final hay = '${item.displayTitle} ${item.artist} ${item.album} ${item.fileName}'.toLowerCase();
        if (!hay.contains(query)) continue;
      }
      visibleIndices.add(i);
    }

    // Smart auto-follow: jump to active song ONLY when a NEW song starts AND user isn't browsing.
    if (queue.isRunning &&
        _followActive &&
        queue.activeIndex >= 0 &&
        queue.activeIndex != _lastFollowedIndex) {
      final visiblePos = visibleIndices.indexOf(queue.activeIndex);
      if (visiblePos >= 0) {
        _lastFollowedIndex = queue.activeIndex;
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToListPosition(visiblePos));
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          queue.isRunning && queue.batchTotal > 0
              ? 'Uploading ${queue.batchProcessed}/${queue.batchTotal}'
              : 'YT Music Uploader',
        ),
        actions: [
          if (queue.failedCount > 0 && !queue.isRunning)
            IconButton(
              tooltip: 'Retry failed',
              onPressed: () => ref.read(uploadQueueProvider.notifier).retryFailed(),
              icon: const Icon(Icons.replay_rounded),
            ),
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
      floatingActionButton: queue.isRunning && !_followActive && queue.activeIndex >= 0
          ? FloatingActionButton(
              tooltip: 'Follow current upload',
              onPressed: () {
                setState(() => _followActive = true);
                final visiblePos = visibleIndices.indexOf(queue.activeIndex);
                if (visiblePos >= 0) _scrollToListPosition(visiblePos);
              },
              child: const Icon(Icons.my_location_rounded),
            )
          : null,
      body: Column(
        children: [
          if (!(account?.isYtmConnected ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Card(
                child: ListTile(
                  leading: Icon(Icons.cookie_outlined, color: TubeVaultTheme.statusWarnColor(context)),
                  title: const Text('Connect YouTube Music session'),
                  subtitle: const Text('One-time in-app login in Accounts.'),
                  trailing: FilledButton.tonal(
                    onPressed: widget.onOpenAccounts,
                    child: const Text('Connect'),
                  ),
                ),
              ),
            ),

          // Live batch progress bar (125 / 3500)
          if (queue.isRunning || queue.isScanningCloud || queue.statusMessage.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              queue.statusMessage,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(fontWeight: FontWeight.w500),
                            ),
                          ),
                          if (queue.isRunning && queue.batchTotal > 0) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '${queue.batchProcessed} / ${queue.batchTotal}',
                                style: text.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (queue.isRunning && queue.batchTotal > 0) ...[
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (queue.batchProcessed / queue.batchTotal).clamp(0.0, 1.0),
                        ),
                      ] else if (queue.isScanningCloud) ...[
                        const SizedBox(height: 6),
                        const LinearProgressIndicator(),
                      ],
                    ],
                  ),
                ),
              ),
            ),

          // Action buttons
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (Platform.isAndroid) ...[
                    FilledButton.tonalIcon(
                      onPressed: queue.isRunning ? null : _scanMusicLibrary,
                      icon: const Icon(Icons.library_music_outlined, size: 18),
                      label: const Text('Scan Music Library'),
                    ),
                    const SizedBox(width: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: queue.isRunning ? null : _pickFolder,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('Scan Folder'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: queue.isRunning ? null : _pickFiles,
                    icon: const Icon(Icons.audio_file_outlined, size: 18),
                    label: const Text('Add Files'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: queue.isScanningCloud
                        ? null
                        : () => ref.read(uploadQueueProvider.notifier).scanCloudLibraryAndMatch(),
                    icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                    label: const Text('Scan Cloud Library'),
                  ),
                ],
              ),
            ),
          ),

          // Primary CTA + Toggles
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!queue.isRunning)
                  FilledButton.icon(
                    onPressed: queue.selectedCount == 0
                        ? null
                        : () {
                            setState(() {
                              _followActive = true;
                              _lastFollowedIndex = -1;
                            });
                            ref.read(uploadQueueProvider.notifier).startQueue();
                          },
                    icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                    label: Text(
                      queue.selectedCount > 0
                          ? 'Upload Selected (${queue.selectedCount})'
                          : 'Start Upload',
                    ),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: () => ref.read(uploadQueueProvider.notifier).stopAfterCurrent(),
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: const Text('Stop After Current'),
                  ),
                FilterChip(
                  avatar: const Icon(Icons.cloud_done_outlined, size: 15),
                  label: const Text('Skip in cloud'),
                  selected: queue.skipCloudDuplicates,
                  onSelected: (v) =>
                      ref.read(uploadQueueProvider.notifier).setSkipCloudDuplicates(v),
                ),
                FilterChip(
                  avatar: const Icon(Icons.transform_rounded, size: 15),
                  label: const Text('Auto → 320k M4A'),
                  selected: queue.autoConvertToM4a,
                  onSelected: queue.isRunning
                      ? null
                      : (v) => ref.read(uploadQueueProvider.notifier).setAutoConvert(v),
                ),
                PopupMenuButton<int>(
                  tooltip: 'Parallel uploads',
                  enabled: !queue.isRunning,
                  onSelected: (n) => ref.read(uploadQueueProvider.notifier).setConcurrency(n),
                  itemBuilder: (_) => [1, 2, 4, 6, 8]
                      .map((n) => PopupMenuItem<int>(
                            value: n,
                            child: Text('${n}x parallel upload${n == 4 ? ' (recommended)' : ''}'),
                          ))
                      .toList(),
                  child: Chip(
                    avatar: const Icon(Icons.speed_rounded, size: 15),
                    label: Text('${queue.concurrency}x parallel'),
                  ),
                ),
              ],
            ),
          ),

          // Filter / Selection row when queue has items
          if (queue.items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Filter ${queue.items.length} songs...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: 'Selection actions',
                    icon: const Icon(Icons.checklist_rounded),
                    onSelected: (action) {
                      final ctrl = ref.read(uploadQueueProvider.notifier);
                      switch (action) {
                        case 'all':
                          ctrl.setAllSelected(true);
                        case 'none':
                          ctrl.setAllSelected(false);
                        case 'new':
                          ctrl.selectOnlyUnuploaded();
                        case 'hide':
                          setState(() => _hideCompleted = !_hideCompleted);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'new', child: Text('Select unuploaded only')),
                      const PopupMenuItem(value: 'all', child: Text('Select all')),
                      const PopupMenuItem(value: 'none', child: Text('Deselect all')),
                      PopupMenuItem(
                        value: 'hide',
                        child: Text(_hideCompleted ? 'Show uploaded / skipped' : 'Hide uploaded / skipped'),
                      ),
                    ],
                  ),
                ],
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
                            'Tap "Scan Music Library" to load all songs across nested folders.\n'
                            'Tap "Scan Cloud Library" to unselect songs already uploaded from any device.\n'
                            'FLAC/MP3/M4A upload untouched; WAV/AIFF/OPUS auto-convert to 320 kbps M4A.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                : NotificationListener<UserScrollNotification>(
                    onNotification: (notification) {
                      if (notification.direction != ScrollDirection.idle && _followActive) {
                        setState(() => _followActive = false);
                      }
                      return false;
                    },
                    child: Scrollbar(
                      controller: _scrollController,
                      interactive: true,
                      child: ListView.builder(
                        controller: _scrollController,
                        itemExtent: _rowExtent,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 92),
                        itemCount: visibleIndices.length,
                        itemBuilder: (context, pos) {
                          final idx = visibleIndices[pos];
                          final item = queue.items[idx];
                          final isActive = idx == queue.activeIndex && queue.isRunning;
                          final color = switch (item.status) {
                            UploadStatus.succeeded => TubeVaultTheme.statusOkColor(context),
                            UploadStatus.skippedDuplicate => TubeVaultTheme.statusWarnColor(context),
                            UploadStatus.failed ||
                            UploadStatus.pausedAuth ||
                            UploadStatus.unsupported =>
                              TubeVaultTheme.downRed,
                            UploadStatus.converting => TubeVaultTheme.statusWarnColor(context),
                            UploadStatus.uploading => scheme.primary,
                            UploadStatus.queued => scheme.onSurfaceVariant,
                          };

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Card(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: isActive ? scheme.primary : scheme.outlineVariant,
                                  width: isActive ? 1.6 : 1.0,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Checkbox(
                                          value: item.selected,
                                          onChanged: (item.status == UploadStatus.unsupported ||
                                                  item.status == UploadStatus.uploading ||
                                                  item.status == UploadStatus.converting)
                                              ? null
                                              : (_) => ref
                                                  .read(uploadQueueProvider.notifier)
                                                  .toggleItemSelected(item.path),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                item.displayTitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                              ),
                                              Text(
                                                '${item.artist.isNotEmpty ? '${item.artist} • ' : ''}'
                                                '${Formatters.fileSize(item.sizeBytes)} • ${item.status.label}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: text.bodySmall?.copyWith(color: color),
                                              ),
                                              if (item.status == UploadStatus.uploading ||
                                                  item.status == UploadStatus.converting)
                                                Padding(
                                                  padding: const EdgeInsets.only(top: 3, right: 8),
                                                  child: LinearProgressIndicator(
                                                    minHeight: 3,
                                                    value: item.status == UploadStatus.uploading &&
                                                            item.progress > 0
                                                        ? item.progress
                                                        : null,
                                                  ),
                                                )
                                              else if (item.errorMessage.isNotEmpty &&
                                                  item.status != UploadStatus.succeeded)
                                                Text(
                                                  item.errorMessage,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: text.labelSmall?.copyWith(color: color),
                                                ),
                                            ],
                                          ),
                                        ),
                                        if (item.inCloudLibrary)
                                          Padding(
                                            padding: const EdgeInsets.only(right: 8),
                                            child: Tooltip(
                                              message: 'Already in YouTube Music cloud library',
                                              child: Icon(
                                                Icons.cloud_done_rounded,
                                                size: 18,
                                                color: TubeVaultTheme.statusOkColor(context),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
