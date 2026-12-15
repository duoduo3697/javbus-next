import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/widgets/catalog_image.dart';
import '../../shared/widgets/cached_bytes_image.dart';
import '../../shared/widgets/image_retention.dart';
import 'local_media_repository.dart';
import 'local_playback_session.dart';
import 'local_player_page.dart';

String playbackTime(Duration value) {
  final seconds = value.inSeconds.clamp(0, 1 << 40);
  final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final tail = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600
      ? '${seconds ~/ 3600}:$minutes:$tail'
      : '$minutes:$tail';
}

/// The last resumable file in this list; a live background session takes precedence.
class LocalResumeBanner extends ConsumerWidget {
  const LocalResumeBanner({
    super.key,
    required this.files,
    required this.metadata,
    required this.owner,
    required this.onPlay,
  });
  final List<LocalVideo> files;
  final Map<String, CatalogItem> metadata;
  final String? owner;
  final ValueChanged<LocalVideo>? onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(localMediaProvider);
    final session = ref.watch(localPlaybackProvider);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (session.background && session.current != null) {
          return const LocalPlaybackBanner();
        }
        return ValueListenableBuilder<LocalResume?>(
          valueListenable: repository.recent,
          builder: (context, recent, _) {
            final file = recent == null
                ? null
                : files
                      .where((f) => f.id == recent.fileId && f.available)
                      .firstOrNull;
            if (file == null || recent == null) return const SizedBox.shrink();
            final item = owner == null ? null : metadata[file.bindings[owner]];
            final colors = context.theme.colors;
            void play() => onPlay?.call(file);
            final thumb = item?.coverUrl != null && item?.pageUrl != null
                ? null
                : ref.watch(localVideoThumbnailProvider(file)).asData?.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Material(
                color: colors.background,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onPlay == null ? null : play,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 64,
                            height: 72,
                            child:
                                item?.coverUrl != null && item?.pageUrl != null
                                ? CatalogImage(
                                    url: item!.coverUrl!,
                                    referer: item.pageUrl!,
                                    aspectRatio: null,
                                    fit: BoxFit.cover,
                                    borderRadius: BorderRadius.zero,
                                  )
                                : thumb != null
                                ? Image(
                                    image: CachedBytesImage(
                                      identity: (
                                        'local-thumbnail',
                                        file.id,
                                        file.bytes,
                                        file.modified,
                                      ),
                                      scope: ref.watch(imageRetentionProvider),
                                      load: () async => thumb,
                                    ),
                                    fit: BoxFit.contain,
                                  )
                                : Icon(
                                    FLucideIcons.film,
                                    color: colors.mutedForeground,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '继续播放',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: colors.primary,
                                ),
                              ),
                              Text(
                                item?.displayTitle ?? file.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '已播 ${playbackTime(recent.position)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.mutedForeground,
                                ),
                              ),
                              if (recent.duration > Duration.zero)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: LinearProgressIndicator(
                                    value:
                                        (recent.position.inMilliseconds /
                                                recent.duration.inMilliseconds)
                                            .clamp(0, 1),
                                    color: colors.primary,
                                    backgroundColor: colors.border,
                                    minHeight: 3,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: onPlay == null ? null : play,
                          tooltip: '继续播放 ${item?.displayTitle ?? file.name}',
                          style: IconButton.styleFrom(
                            backgroundColor: colors.primary,
                            foregroundColor: colors.primaryForeground,
                          ),
                          icon: const Icon(FLucideIcons.play),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
