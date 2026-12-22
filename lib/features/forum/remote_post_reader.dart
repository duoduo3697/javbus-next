import '../../shared/widgets/app_feedback.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../shared/data/catalog.dart';
import '../../shared/data/forum_models.dart';
import '../../shared/data/disk_cache.dart';
import '../../shared/data/download_link.dart';
import '../../shared/data/movie_code.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/site_link_opener.dart';
import '../../shared/widgets/copy_feedback.dart';
import '../../shared/widgets/scroll_to_top.dart';
import '../profile/profile_repository.dart';
import '../profile/profile_widgets.dart';
import 'forum_read_repository.dart';
import 'forum_thread_controller.dart';
import 'saved_images_repository.dart';
import 'forum_images.dart';
import 'forum_media_table.dart';
import 'forum_comment_layout.dart';
import 'forum_signature.dart';
import 'forum_reading_bar.dart';
import 'forum_time.dart';
import 'forum_magnets.dart';
import 'post_magnet_sheet.dart';
import 'javbus_forum_parser.dart';
import 'forum_editor.dart';
import 'forum_write_repository.dart';

part 'forum_selectable_text.dart';
part 'forum_reader_rows.dart';
part 'forum_floor_content.dart';

class RemotePostReader extends ConsumerStatefulWidget {
  const RemotePostReader({
    super.key,
    required this.id,
    this.initialReplyId,
    this.initialPageUrl,
  });
  final Uri? initialPageUrl;
  final String id;
  final String? initialReplyId;
  @override
  ConsumerState<RemotePostReader> createState() => RemotePostReaderState();
}

class RemotePostReaderState extends ConsumerState<RemotePostReader>
    with WidgetsBindingObserver {
  CatalogItem? initialSummary;
  late final store = ref.read(localStoreProvider);
  late var reader = ForumThreadController(
    ref.read(forumReadRepositoryProvider)!,
    widget.id,
    originalFloorNumbers:
        widget.initialPageUrl?.queryParameters['authorid'] != null &&
            widget.initialReplyId == null
        ? const {}
        : null,
  );
  ForumThreadController? allReader;
  (String, double)? allAnchor;
  double allOffset = 0;
  bool switching = false, openingMagnet = false, openingLink = false;
  final selectionKey = GlobalKey<SelectionAreaState>();
  final selectionFocus = FocusNode();
  final selectionDelegate = _PressSelectionDelegate();
  bool get onlyAuthor =>
      allReader != null || reader.current?.queryParameters['authorid'] != null;

  Future<void> saveReadingPosition() async {
    timer?.cancel();
    _save();
    await writes.catchError((Object _) {});
  }

  void _selectAtPress(Offset position) {
    final region = selectionKey.currentState?.selectableRegion;
    if (region == null) return;
    selectionFocus.requestFocus();
    selectionDelegate.origin = position;
    region.selectAll(SelectionChangedCause.toolbar);
    selectionDelegate.origin = null;
    if (selectionDelegate.getSelectedContent()?.plainText.isEmpty ?? true) {
      region.clearSelection();
      return;
    }
  }

  Widget _selectionMenu(BuildContext context, SelectableRegionState region) {
    final hash = btHashValue(
      selectionDelegate.getSelectedContent()?.plainText ?? '',
    );
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: [
        for (final item in region.contextMenuButtonItems)
          if (item.type == ContextMenuButtonType.copy)
            ContextMenuButtonItem(
              type: ContextMenuButtonType.copy,
              onPressed: () async {
                final text = selectionDelegate.getSelectedContent()?.plainText;
                if (text == null || text.isEmpty) return;
                await copyText(context, text);
                if (region.mounted) region.clearSelection();
              },
            )
          else
            item,
        if (hash != null)
          ContextMenuButtonItem(
            label: '按 BT 哈希打开',
            onPressed: () async {
              region.hideToolbar();
              await confirmBtHash(context, ref, hash);
              if (region.mounted) region.clearSelection();
            },
          ),
      ],
    );
  }

  void showMagnets() => showPostMagnets(
    context,
    collectForumMagnets(
      reader.floors,
      comments: {
        for (final entry in reader.comments.entries)
          entry.key: entry.value.items,
      },
    ),
  );

  Future<void> toggleAuthor() async {
    if (switching || restoring || returningToFirst || _prepending) return;
    timer?.cancel();
    if (!onlyAuthor) _save();
    final anchor = onlyAuthor ? allAnchor : _anchor();
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    setState(() => switching = true);
    ForumThreadController? candidate;
    try {
      if (!onlyAuthor) {
        final uri = reader.authorOnly;
        if (uri == null) throw const CatalogFailure('网站未提供楼主筛选入口');
        // The native author view renumbers replies; retain only known original numbers.
        candidate = ForumThreadController(
          reader.repository,
          widget.id,
          originalFloorNumbers: {for (final f in reader.floors) f.id: f.floor},
        );
        await candidate.refresh(pageUrl: uri);
        if (!mounted) {
          candidate.dispose();
          return;
        }
        if (candidate.error != null) throw candidate.error!;
        if (candidate.current?.queryParameters['authorid'] !=
            uri.queryParameters['authorid']) {
          throw const CatalogFailure('网站未确认楼主筛选，已有内容已保留');
        }
        reader.removeListener(_changed);
        allReader = reader;
        allAnchor = anchor;
        allOffset = offset;
        reader = candidate;
        candidate = null;
      } else {
        if (allReader == null) {
          candidate = ForumThreadController(reader.repository, widget.id);
          await candidate.refresh();
          if (!mounted) {
            candidate.dispose();
            return;
          }
          if (candidate.error != null) throw candidate.error!;
        }
        reader.removeListener(_changed);
        reader.dispose();
        reader = allReader ?? candidate!;
        candidate = null;
        allReader = null;
      }
      reader.addListener(_changed);
      keys.clear();
      _beginRestoration();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (scroll.hasClients) scroll.jumpTo(0);
      if (!onlyAuthor) {
        if (allAnchor != null) {
          await _seek(allAnchor!.$1, allAnchor!.$2);
        } else if (scroll.hasClients) {
          scroll.jumpTo(allOffset.clamp(0, scroll.position.maxScrollExtent));
        }
      }
    } on Object catch (error) {
      candidate?.dispose();
      if (mounted) {
        inform(
          context,
          error is CatalogFailure ? error.message : '切换失败，已有内容已保留',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          switching = false;
        });
        _finishRestoration();
      }
    }
  }

  final scroll = ScrollController();
  final showFirstFloor = ValueNotifier(false);
  bool returningToFirst = false;
  bool get _startsAfterFirstPage {
    final uri = reader.current;
    return uri != null &&
        JavbusForumParser.canonicalThreadUri(uri).queryParameters['page'] !=
            '1';
  }

  void _updateFirstFloorAction() {
    if (_startsAfterFirstPage) {
      showFirstFloor.value = true;
    } else if (scroll.hasClients) {
      final height = scroll.position.viewportDimension;
      if (scroll.offset > height * 2) showFirstFloor.value = true;
      if (scroll.offset < height * .5) showFirstFloor.value = false;
    }
  }

  Future<void> _returnToFirstFloor() async {
    if (switching || restoring || returningToFirst || _prepending) return;
    if (!_startsAfterFirstPage) {
      _positionTrusted = true;
      if (scroll.hasClients) scroll.jumpTo(0);
      _updateFirstFloorAction();
      return;
    }
    timer?.cancel();
    _save();
    setState(() => returningToFirst = true);
    ForumThreadController? candidate = ForumThreadController(
      reader.repository,
      widget.id,
      originalFloorNumbers: reader.originalFloorNumbers,
    );
    try {
      // Read separately so a failure leaves the current page and anchor intact.
      await candidate.refresh(
        pageUrl: onlyAuthor
            ? reader.current!.replace(
                queryParameters: {
                  ...reader.current!.queryParameters,
                  'page': '1',
                },
              )
            : null,
      );
      if (!mounted) return;
      if (candidate.error != null) throw candidate.error!;
      if (candidate.current == null ||
          JavbusForumParser.canonicalThreadUri(candidate.current!)
                  .queryParameters['page'] !=
              '1') {
        throw const CatalogFailure('网站未返回首楼页，已保留阅读位置，请重试');
      }
      reader.removeListener(_changed);
      reader.dispose();
      reader = candidate;
      candidate = null;
      reader.addListener(_changed);
      keys.clear();
      _positionTrusted = true;
      _beginRestoration();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && scroll.hasClients) scroll.jumpTo(0);
    } on Object catch (error) {
      if (mounted) {
        inform(
          context,
          error is CatalogFailure ? error.message : '首楼读取失败，已保留阅读位置，请重试',
        );
      }
    } finally {
      candidate?.dispose();
      if (mounted) {
        setState(() {
          returningToFirst = false;
        });
        _finishRestoration();
        _updateFirstFloorAction();
      }
    }
  }

  final viewport = GlobalKey();
  final keys = <String, GlobalKey>{};
  // Keep geometry with the reader, without retaining offscreen image bytes.
  final imageSizes = <String, Size>{};
  Timer? timer;
  Timer? timeTimer;
  final timeTicks = ValueNotifier(0);
  bool timeVisible = false;
  bool foreground = true;
  bool restoring = true;
  bool _hasPresentedContent = false;
  final _contentBoundary = GlobalKey();
  ui.Image? _heldFrame;

  // Position recovery can span several lazy-layout frames. Keep the last
  // readable frame on screen instead of exposing either blank content or the
  // intermediate seek. This image lives only for the current recovery.
  void _beginRestoration() {
    if (_heldFrame == null && _hasPresentedContent) {
      final boundary = _contentBoundary.currentContext?.findRenderObject();
      if (boundary is RenderRepaintBoundary &&
          boundary.hasSize &&
          !boundary.debugNeedsPaint) {
        _heldFrame = boundary.toImageSync(
          pixelRatio: math.min(2, MediaQuery.devicePixelRatioOf(context)),
        );
      }
    }
    setState(() => restoring = true);
  }

  void _finishRestoration() {
    if (!mounted) return;
    final frame = _heldFrame;
    setState(() {
      restoring = false;
      if (reader.item == null) _hasPresentedContent = false;
      _heldFrame = null;
    });
    // A cache response and a fresh response may arrive in the same event turn.
    // A revealed widget is only capturable after its first visible paint.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !restoring && reader.item != null) {
        _hasPresentedContent = true;
      }
      frame?.dispose();
    });
  }

  bool _positionTrusted = true, _prepending = false;
  int _seeking = 0, _userScrollEpoch = 0;
  bool _geometryScheduled = false;
  (String, double)? _geometryAnchor;

  void _rememberImageSize(String url, Size size) {
    if (imageSizes[url] == size) return;
    imageSizes[url] = size;
    if (!mounted ||
        restoring ||
        _prepending ||
        _seeking > 0 ||
        !_positionTrusted ||
        !scroll.hasClients ||
        scroll.position.isScrollingNotifier.value ||
        _geometryScheduled) {
      return;
    }
    final anchor = _anchor();
    if (anchor == null) return;
    _geometryAnchor = anchor;
    _geometryScheduled = true;
    timer?.cancel();
    final epoch = _userScrollEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final target = _geometryAnchor;
        if (!mounted ||
            epoch != _userScrollEpoch ||
            restoring ||
            _prepending ||
            _seeking > 0 ||
            target == null ||
            !scroll.hasClients ||
            scroll.position.isScrollingNotifier.value) {
          return;
        }
        final node = keys[target.$1]?.currentContext?.findRenderObject();
        final box = viewport.currentContext?.findRenderObject();
        if (node is! RenderBox ||
            !node.attached ||
            !node.hasSize ||
            box is! RenderBox ||
            !box.attached ||
            !box.hasSize) {
          return;
        }
        // Geometry updates only compensate for the current visible anchor.
        // A full seek first aligns the row to the top and flashes older images
        // before restoring the intra-row offset on the following frame.
        final extra = target.$2.clamp(
          -scroll.position.viewportDimension,
          math.max(0, node.size.height - 1),
        );
        final gap =
            node.localToGlobal(Offset.zero).dy -
            box.localToGlobal(Offset.zero).dy +
            extra;
        final desired = (scroll.offset + gap).clamp(
          scroll.position.minScrollExtent,
          scroll.position.maxScrollExtent,
        );
        if ((desired - scroll.offset).abs() >= .5) {
          scroll.jumpTo(desired.toDouble());
        }
      } finally {
        _geometryAnchor = null;
        _geometryScheduled = false;
      }
    });
  }

  bool composing = false;
  bool visited = false;
  Future<void> writes = Future.value();
  String get positionKey => 'forum-reading/${widget.id}';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    initialSummary = ref.read(catalogProvider).find(widget.id);
    scroll.addListener(_scroll);
    reader.addListener(_changed);
    unawaited(_start());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    timeVisible = TickerMode.valuesOf(context).enabled;
    _updateTimeTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      timer?.cancel();
      _save();
    }
    foreground = state == AppLifecycleState.resumed;
    _updateTimeTimer();
  }

  void _updateTimeTimer() {
    timeTimer?.cancel();
    if (!foreground || !timeVisible) return;
    timeTicks.value++;
    timeTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => timeTicks.value++,
    );
  }

  Widget _timeLabel(String value) => ValueListenableBuilder(
    valueListenable: timeTicks,
    builder: (context, _, _) {
      final label = ForumTime.label(value, now: reader.displayNow);
      return Semantics(
        label: '$label，发布于${ForumTime.full(value)}',
        excludeSemantics: true,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            height: 14 / 11,
            color: context.theme.colors.mutedForeground,
          ),
        ),
      );
    },
  );

  Future<void> _start() async {
    Map<String, dynamic>? saved;
    try {
      final raw = await store.readRecord(positionKey);
      if (raw != null) saved = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      /* Fall back to the first page. */
    }
    if (!mounted) return;
    Uri? uri;
    if (widget.initialPageUrl != null || widget.initialReplyId != null) {
      saved = null;
    }
    final candidate =
        widget.initialPageUrl ??
        Uri.tryParse(saved?['page'] is String ? saved!['page'] as String : '');
    if (candidate != null && JavbusForumParser.postId(candidate) == widget.id) {
      uri = candidate;
    }
    if (widget.initialReplyId != null) uri = null;
    _positionTrusted = saved == null && widget.initialReplyId == null;
    (String, double)? previewAnchor;
    await reader.restore(
      pageUrl: uri,
      pid: widget.initialReplyId,
      onPreview: () async {
        final pid = saved?['pid'];
        if (pid is String && reader.floors.any((f) => f.id == pid)) {
          final block = saved?['block'] is int ? saved!['block'] as int : -1;
          await _restoreAnchor(
            '$pid:${block >= 100000 ? -3 : block}',
            (saved?['offset'] as num?)?.toDouble() ?? 0,
          );
        }
        _finishRestoration();
      },
      beforeFresh: () {
        if (!restoring) previewAnchor = _anchor();
        if (mounted) _beginRestoration();
        timer?.cancel();
      },
    );
    if (!mounted) return;
    if (previewAnchor != null && reader.item != null) {
      await _restoreAnchor(previewAnchor!.$1, previewAnchor!.$2);
      _finishRestoration();
      return;
    }
    final pid =
        widget.initialReplyId ??
        (saved?['pid'] is String ? saved!['pid'] as String : null);
    if (pid != null && reader.floors.any((f) => f.id == pid)) {
      final savedBlock = widget.initialReplyId == null && saved?['block'] is int
          ? saved!['block'] as int
          : -1;
      // Old versions stored each signature block as a separate sliver row.
      final block = savedBlock >= 100000 ? -3 : savedBlock;
      await _restoreAnchor(
        '$pid:$block',
        widget.initialReplyId == null && saved?['offset'] is num
            ? (saved!['offset'] as num).toDouble()
            : 0,
      );
    } else if (pid != null) {
      if (mounted && reader.item != null) {
        inform(context, '目标楼层已删除或当前不可见，已保留原阅读记录');
      }
    }
    _finishRestoration();
  }

  Future<void> _refreshCurrent() async {
    if (_prepending || restoring || switching || returningToFirst) return;
    if (reader.previous != null) {
      await loadEarlier();
      return;
    }
    timer?.cancel();
    final anchor = _anchor();
    _beginRestoration();
    try {
      final floor = anchor == null
          ? null
          : reader.floors
                .where((f) => f.id == anchor.$1.split(':').first)
                .firstOrNull;
      final page = floor?.pageUri ?? reader.current;
      if (page != null) await reader.refreshPage(page);
      if (mounted &&
          reader.error == null &&
          reader.item != null &&
          anchor != null) {
        await _restoreAnchor(anchor.$1, anchor.$2);
      }
    } finally {
      _finishRestoration();
    }
  }

  void _changed() {
    _updateFirstFloorAction();
    final item = reader.item;
    if (item != null && !visited) {
      visited = true;
      final scope = ProviderScope.containerOf(context, listen: false);
      unawaited(
        ref
            .read(favoritesProvider.notifier)
            .observe(item)
            .catchError((Object _) {}),
      );
      unawaited(
        store
            .visit(widget.id, 'post', summary: item)
            .then((_) {
              scope.invalidate(browsingProvider('post'));
              scope.invalidate(catalogSummaryProvider(widget.id));
            })
            .catchError((Object _) {}),
      );
    }
  }

  void _scroll() {
    _updateFirstFloorAction();
    if (restoring ||
        returningToFirst ||
        _prepending ||
        _seeking > 0 ||
        _geometryScheduled) {
      return;
    }
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 500), _save);
    if (scroll.hasClients &&
        scroll.position.extentBefore < 120 &&
        scroll.position.userScrollDirection == ScrollDirection.forward &&
        reader.previous != null &&
        reader.error == null) {
      unawaited(loadEarlier());
    } else if (scroll.hasClients &&
        scroll.position.extentAfter < 240 &&
        reader.error == null) {
      reader.more();
    }
  }

  Future<void> loadEarlier() async {
    if (_prepending || restoring || switching || reader.loading) return;
    var anchor = _anchor();
    timer?.cancel();
    _prepending = true;
    void beforeFresh() => anchor = _anchor() ?? anchor;
    try {
      if (reader.failedEarlier) {
        await reader.retry(beforeFresh: beforeFresh);
      } else {
        await reader.earlier(beforeFresh: beforeFresh);
      }
      final target = anchor;
      if (!mounted ||
          reader.error != null ||
          target == null ||
          reader.item == null) {
        return;
      }
      _beginRestoration();
      await _restoreAnchor(target.$1, target.$2);
    } finally {
      _prepending = false;
      _finishRestoration();
    }
  }

  void _save() {
    if (!scroll.hasClients ||
        !_positionTrusted ||
        _geometryScheduled ||
        _prepending ||
        _seeking > 0 ||
        restoring ||
        switching ||
        onlyAuthor ||
        reader.item == null) {
      return;
    }
    final box = viewport.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final top = box.localToGlobal(Offset.zero).dy,
        bottom = top + box.size.height;
    for (final entry in _readingEntries()) {
      final node = keys[entry.key]?.currentContext?.findRenderObject();
      if (node is! RenderBox || !node.hasSize) continue;
      final y = node.localToGlobal(Offset.zero).dy;
      if (y + node.size.height <= top || y >= bottom) continue;
      final uri = entry.floor.pageUri;
      if (uri == null) return;
      final page =
          int.tryParse(uri.queryParameters['page'] ?? '') ??
          int.tryParse(
            RegExp(r'^/forum/thread-\d+-(\d+)-')
                    .firstMatch(uri.path)
                    ?.group(1) ??
                '',
          ) ??
          1;
      final value = jsonEncode({
        'pid': entry.floor.id,
        if (entry.floor.floor != null) 'floor': entry.floor.floor,
        'block': entry.block,
        'offset': math.max(0, top - y),
        'page': JavbusForumParser.threadUri(widget.id, page: page).toString(),
      });
      writes = writes
          .catchError((Object _) {})
          .then((_) => store.writeRecord(positionKey, value));
      unawaited(writes.catchError((Object _) {}));
      return;
    }
  }

  Future<void> _restoreAnchor(String target, double offset) async {
    final epoch = _userScrollEpoch;
    final found = await _seek(target, offset);
    if (!mounted || epoch != _userScrollEpoch) return;
    _positionTrusted = found;
    if (!found) {
      // A missing block may still have a readable floor. Do not replace the old
      // record until the user deliberately starts reading from this fallback.
      await _seek('${target.split(':').first}:-1', 0);
      if (mounted) inform(context, '原阅读位置已变化，已保留原记录');
    }
  }

  Future<bool> _seek(String target, double offset) async {
    final epoch = _userScrollEpoch;
    final rows = _entries();
    final parts = target.split(':');
    final pid = parts.first, block = int.tryParse(parts.last);
    var rowIndex = rows.indexWhere((row) => row.key == target);
    if (rowIndex < 0 && block != null) {
      rowIndex = rows.indexWhere((row) {
        if (row.floor.id != pid) return false;
        if (row.block == -1 &&
            ((block == 0 && row.floor.floor != 1) ||
                (block == -4 && _timeInHeader(row.floor)))) {
          return true;
        }
        return block >= 0 &&
            row.block >= 0 &&
            row.block <= block &&
            block <
                row.block +
                    (row.quote.isNotEmpty
                        ? row.quote.fold<int>(0, (n, b) => n + b.sourceSpan)
                        : row.content?.sourceSpan ?? 1);
      });
    }
    if (rowIndex < 0) return false;
    final rowKey = rows[rowIndex].key;
    final visited = <(int, int, int), int>{};
    var attempts = 0, emptyFrames = 0;
    _seeking++;
    timer?.cancel();
    try {
      // Navigate by row indexes and measured geometry in either direction.
      // The bound scales with actual content, rather than a fixed screen count.
      while (mounted && attempts++ <= rows.length * 2 + 8) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || !scroll.hasClients || epoch != _userScrollEpoch) {
          return false;
        }
        final ctx =
            keys[target]?.currentContext ?? keys[rowKey]?.currentContext;
        if (ctx != null && ctx.mounted) {
          final node = ctx.findRenderObject();
          if (node == null || !node.attached) return false;
          // Lazy slivers may correct their estimated offsets on the next
          // layout. Verify the actual anchor after each correction.
          for (var correction = 0; correction < 4; correction++) {
            await WidgetsBinding.instance.endOfFrame;
            if (!mounted || !scroll.hasClients || epoch != _userScrollEpoch) {
              return false;
            }
            final context =
                keys[target]?.currentContext ?? keys[rowKey]?.currentContext;
            final anchor = context?.findRenderObject();
            final viewportBox = viewport.currentContext?.findRenderObject();
            if (anchor is! RenderBox ||
                !anchor.hasSize ||
                viewportBox is! RenderBox) {
              break;
            }
            final extra = offset.clamp(
              -scroll.position.viewportDimension,
              math.max(0, anchor.size.height - 1),
            );
            final gap =
                anchor.localToGlobal(Offset.zero).dy -
                viewportBox.localToGlobal(Offset.zero).dy +
                extra;
            final desired = (scroll.offset + gap).clamp(
              scroll.position.minScrollExtent,
              scroll.position.maxScrollExtent,
            );
            if ((desired - scroll.offset).abs() < .5) return true;
            scroll.jumpTo(desired.toDouble());
          }
          continue;
        }
        final box = viewport.currentContext?.findRenderObject();
        if (box is! RenderBox || !box.hasSize) return false;
        final top = box.localToGlobal(Offset.zero).dy;
        final mountedRows = <(int, RenderBox)>[];
        for (var i = 0; i < rows.length; i++) {
          final node = keys[rows[i].key]?.currentContext?.findRenderObject();
          if (node is RenderBox && node.attached && node.hasSize) {
            mountedRows.add((i, node));
          }
        }
        if (mountedRows.isEmpty) {
          if (++emptyFrames > 3) return false;
          continue;
        }
        emptyFrames = 0;
        final state = (
          mountedRows.first.$1,
          mountedRows.last.$1,
          scroll.offset.round(),
        );
        final repeats = visited.update(state, (n) => n + 1, ifAbsent: () => 1);
        if (repeats > 3) return false;
        final nearest = mountedRows.reduce(
          (a, b) => (a.$1 - rowIndex).abs() <= (b.$1 - rowIndex).abs() ? a : b,
        );
        final average =
            mountedRows.fold<double>(
              0,
              (sum, row) => sum + row.$2.size.height,
            ) /
            mountedRows.length;
        final direction = rowIndex > nearest.$1 ? 1.0 : -1.0;
        final distance = (rowIndex - nearest.$1).abs();
        final estimated =
            scroll.offset +
            nearest.$2.localToGlobal(Offset.zero).dy -
            top +
            direction * distance * math.max(1, average);
        final step = scroll.position.viewportDimension * .8;
        final desired = direction > 0
            ? math.max(estimated, scroll.offset + step)
            : math.min(estimated, scroll.offset - step);
        final next = desired.clamp(
          scroll.position.minScrollExtent,
          scroll.position.maxScrollExtent,
        );
        scroll.jumpTo(next.toDouble());
      }
      return false;
    } finally {
      _seeking--;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timeTimer?.cancel();
    _heldFrame?.dispose();
    timeTicks.dispose();
    timer?.cancel();
    _save();
    reader.removeListener(_changed);
    reader.dispose();
    allReader?.dispose();
    scroll.dispose();
    showFirstFloor.dispose();
    selectionFocus.dispose();
    selectionDelegate.dispose();
    super.dispose();
  }

  Future<void> _link(String link) async {
    if (isDownloadLink(link)) {
      if (openingMagnet) return;
      openingMagnet = true;
      await openPostMagnet(context, ref, link);
      openingMagnet = false;
      return;
    }
    final uri = Uri.tryParse(link);
    if (uri == null) {
      inform(context, '链接地址无效');
      return;
    }
    if (openingLink) return;
    openingLink = true;
    try {
      await openSiteLink(context, ref, uri);
    } finally {
      openingLink = false;
    }
  }

  Future<void> _movieCode(String code) async {
    if (openingLink) return;
    openingLink = true;
    try {
      await saveReadingPosition();
      if (!mounted) return;
      await context.push(
        Uri(path: '/search', queryParameters: {'q': code}).toString(),
      );
    } finally {
      openingLink = false;
    }
  }

  (String, double)? _anchor() {
    final box = viewport.currentContext?.findRenderObject();
    if (box is! RenderBox) return null;
    final top = box.localToGlobal(Offset.zero).dy;
    for (final entry in _readingEntries()) {
      final node = keys[entry.key]?.currentContext?.findRenderObject();
      if (node is! RenderBox || !node.hasSize) continue;
      final y = node.localToGlobal(Offset.zero).dy;
      if (y + node.size.height > top && y < top + box.size.height) {
        return (entry.key, top - y);
      }
    }
    return null;
  }

  Future<void> _compose(
    ForumWriteKind kind, {
    ForumReply? floor,
    ForumComment? comment,
  }) async {
    if (selectionDelegate.value.status != SelectionStatus.none) {
      selectionKey.currentState?.selectableRegion.clearSelection();
      return;
    }
    if (composing) return;
    if (ref.read(forumWriteRepositoryProvider) == null) {
      inform(
        context,
        kind == ForumWriteKind.reply ? '回复发布尚未接入，本轮仅支持浏览' : '点评发布尚未接入，本轮仅支持浏览',
      );
      return;
    }
    if (ref.read(profileProvider).asData?.value.signedIn != true) {
      context.push('/me/login');
      return;
    }
    final page =
        floor?.pageUri ??
        reader.current ??
        JavbusForumParser.threadUri(widget.id);
    final target = ForumWriteTarget(
      postId: widget.id,
      kind: kind,
      page: page,
      pid: floor?.id,
      replyTo: comment?.author,
      label: floor == null ? '当前主题' : '#${floor.floor ?? ''} ${floor.author}',
    );
    ForumSubmitResult? result;
    setState(() => composing = true);
    try {
      final writer = ref.read(forumWriteRepositoryProvider)!;
      final owner = ref.read(profileProvider).requireValue.owner;
      final pending = await writer.pending(target.draftKey(owner));
      final prepared = pending == null ? await writer.prepare(target) : null;
      if (!mounted) return;
      result = await showRemoteReplyEditor(
        context,
        target: target,
        preparedForm: prepared,
      );
    } catch (e) {
      if (mounted) {
        final message = e is ForumWriteFailure
            ? e.message
            : e is CatalogFailure
            ? e.message
            : '站点权限暂未能核对，请重试';
        inform(
          context,
          kind == ForumWriteKind.append &&
                  RegExp(r'沒.*開啟|没.*开启|未.*開啟|未.*开启').hasMatch(message)
              ? '网站暂未开放追评'
              : message,
        );
      }
      return;
    } finally {
      if (mounted) setState(() => composing = false);
    }
    if (!mounted || result == null) return;
    final owner = ref.read(profileProvider).asData?.value.owner;
    if (owner != null) {
      final cache = ref.read(diskCacheProvider);
      await cache?.removePrefix('v1/thread/$owner/${widget.id}/');
      await cache?.removePrefix('v1/feed/$owner/kind=post');
    }
    if (!mounted) return;
    final submitted = result;
    if (kind != ForumWriteKind.reply && !submitted.moderated && floor != null) {
      final anchor = _anchor();
      _beginRestoration();
      try {
        await reader.refreshFloor(floor.id, page);
        if (mounted && anchor != null) await _seek(anchor.$1, anchor.$2);
      } catch (_) {
        if (mounted) inform(context, '已提交到网站，楼层暂未刷新，请稍后下拉刷新');
      } finally {
        _finishRestoration();
      }
    }
    if (!mounted) return;
    showAppFeedback(
      context,
      submitted.moderated
          ? '已提交，等待网站审核'
          : !submitted.draftCleared
          ? '已发布，本地草稿暂未清理，请先核对帖子'
          : switch (kind) {
              ForumWriteKind.reply => '回复已发布',
              ForumWriteKind.comment => '评论回复已发布',
              ForumWriteKind.append => '追评已发布',
            },
      kind: !submitted.draftCleared
          ? AppFeedbackKind.error
          : AppFeedbackKind.info,
      actionLabel:
          kind == ForumWriteKind.reply &&
              submitted.pid != null &&
              submitted.page != null
          ? '查看新回复'
          : null,
      onAction:
          kind == ForumWriteKind.reply &&
              submitted.pid != null &&
              submitted.page != null
          ? () async {
              if (onlyAuthor) await toggleAuthor();
              if (!mounted) return;
              _beginRestoration();
              try {
                await reader.refresh(pageUrl: submitted.page);
                if (mounted) await _seek('${submitted.pid}:-1', 0);
              } finally {
                _finishRestoration();
              }
            }
          : null,
    );
  }

  Future<void> _floorMenu(
    ForumReply floor, {
    ForumComment? comment,
    Offset? selectionAt,
    Offset? menuAt,
  }) async {
    final point = selectionAt;
    final author = comment?.author ?? floor.author;
    final authorId = comment == null ? floor.authorId : comment.authorId;
    final time = comment == null ? floor.time : comment.time;
    final ownFloor =
        comment == null &&
        floor.floor != 1 &&
        floor.authorId != null &&
        ref.read(profileProvider).asData?.value.owner ==
            'javbus:user:${floor.authorId}';
    final action = await chooseAppMenu<String>(
      context,
      label: '$author的评论操作',
      position: menuAt ?? selectionAt,
      footer: time == null ? null : ForumTime.full(time),
      items: [
        const AppMenuItem(
          value: 'reply',
          label: '回复这条评论',
          icon: FLucideIcons.reply,
        ),
        const AppMenuItem(
          value: 'copy',
          label: '复制全部',
          icon: FLucideIcons.copy,
        ),
        if (point != null)
          const AppMenuItem(
            value: 'select',
            label: '选中复制',
            icon: FLucideIcons.textSelect,
          ),
        if (authorId != null)
          const AppMenuItem(
            value: 'space',
            label: '查看作者空间',
            icon: FLucideIcons.user,
            trailing: FLucideIcons.chevronRight,
            dividerBefore: true,
          ),
        if (ownFloor)
          const AppMenuItem(
            value: 'append',
            label: '追评',
            icon: FLucideIcons.penLine,
          ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'reply':
        await _compose(ForumWriteKind.comment, floor: floor, comment: comment);
      case 'copy':
        await copyText(context, comment?.body ?? floor.body);
      case 'select':
        if (point != null) _selectAtPress(point);
      case 'space':
        if (authorId != null) context.push('/space/javbus:user:$authorId');
      case 'append':
        await _compose(ForumWriteKind.append, floor: floor);
    }
  }

  void _gallery(
    ForumImage selected,
    ForumReply floor, {
    bool showMenu = false,
  }) {
    final images =
        [
              ...floor.content,
              ...floor.signature,
              for (final c
                  in reader.comments[floor.id]?.items ?? <ForumComment>[])
                ...c.content,
            ]
            .expand((b) => b.leaves)
            .map((b) => b.image)
            .whereType<ForumImage>()
            .toList();
    final index = images.indexOf(selected);
    if (index < 0) return;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ForumImageGallery(
          images: images,
          referer: floor.pageUri!.toString(),
          owner: ref.read(profileProvider).requireValue.owner,
          initialIndex: index,
          showMenu: showMenu,
          postId: widget.id,
          postSource: () async {
            var item = reader.item!;
            var first = reader.floors.where((f) => f.floor == 1).firstOrNull;
            if (first == null) {
              final page = await ref
                  .read(forumReadRepositoryProvider)!
                  .thread(widget.id);
              item = page.item;
              first = page.floors.where((f) => f.floor == 1).firstOrNull;
            }
            return ImagePostSource(
              id: widget.id,
              title: item.title,
              author: first?.author ?? '作者未知',
              published: first?.time,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader,
    builder: (context, _) {
      final item = reader.item;
      if (item == null) {
        return ReadFailureBoundary(
          error: reader.loading ? null : reader.error,
          onLogin: () => context.push('/me/login'),
          child: RefreshIndicator(
            onRefresh: _start,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: reader.loading
                        ? const CircularProgressIndicator()
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final rows = _entries(), colors = context.theme.colors;
      final rowIndexes = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
      final views =
          (item.tags.isNotEmpty
                  ? item.tags
                  : initialSummary?.tags ?? <String>[])
              .where((tag) => tag.startsWith('浏览 '))
              .firstOrNull;
      final content = ColoredBox(
        color: colors.card,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RefreshIndicator(
                    onRefresh: _refreshCurrent,
                    child: SizedBox(
                      key: viewport,
                      child: CustomScrollView(
                        key: ValueKey('reader-${widget.id}'),
                        controller: scroll,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (reader.loadingEarlier)
                            SliverToBoxAdapter(
                              child: _width(
                                const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 8,
                                  ),
                                  child: Center(
                                    child: SizedBox.square(
                                      dimension: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: _width(
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  16,
                                  20,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.title,
                                            style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w600,
                                              height: 1.4,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        TextButton(
                                          onPressed: switching || restoring
                                              ? null
                                              : toggleAuthor,
                                          style: TextButton.styleFrom(
                                            foregroundColor: colors.primary,
                                            minimumSize: const Size(64, 48),
                                          ),
                                          child: Text(
                                            onlyAuthor ? '看全部' : '看楼主',
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 4,
                                      children: [
                                        if (item.board != null)
                                          Text(
                                            item.board!.label,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.mutedForeground,
                                            ),
                                          ),
                                        if (views != null)
                                          Text(
                                            views,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.mutedForeground,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          SliverList.builder(
                            itemCount: rows.length,
                            findChildIndexCallback: (key) =>
                                key is ValueKey<String>
                                ? rowIndexes[key.value]
                                : null,
                            itemBuilder: (context, i) {
                              final row = rows[i], floor = row.floor;
                              final beforeReplies =
                                  i + 1 < rows.length &&
                                  rows[i + 1].block == -2;
                              return _width(
                                Padding(
                                  key: keys.putIfAbsent(row.key, GlobalKey.new),
                                  padding: EdgeInsets.fromLTRB(
                                    20 +
                                        (row.block != -1 &&
                                                (floor.floor != 1 ||
                                                    row.block == -2)
                                            ? ForumCommentLayout.contentInset
                                            : 0),
                                    0,
                                    20,
                                    row.block == -2 ||
                                            row.block == -4 ||
                                            (row.block == -1 &&
                                                _timeInHeader(floor)) ||
                                            beforeReplies
                                        ? 8
                                        : floor.floor == 1
                                        ? 10
                                        : ForumCommentLayout.textGap,
                                  ),
                                  child: row.block == -1
                                      ? _floorHeader(row)
                                      : row.block == -4
                                      ? _timeLabel(floor.time!)
                                      : row.block == -3
                                      ? ForumSignature(
                                          key: ValueKey(
                                            'signature-${floor.id}',
                                          ),
                                          children: [
                                            for (final block in floor.signature)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 6,
                                                ),
                                                child: _block(
                                                  block,
                                                  floor,
                                                  signature: true,
                                                ),
                                              ),
                                          ],
                                        )
                                      : row.block == -2
                                      ? _comments(floor)
                                      : row.quote.isNotEmpty
                                      ? _quote(row)
                                      : _block(row.content!, floor),
                                ),
                                key: ValueKey(row.key),
                              );
                            },
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding:
                                  !reader.loading &&
                                      reader.error == null &&
                                      reader.next == null
                                  ? const EdgeInsets.fromLTRB(20, 12, 20, 16)
                                  : const EdgeInsets.all(20),
                              child: Center(
                                child: reader.loading && !reader.loadingEarlier
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : reader.error != null &&
                                          !reader.failedEarlier
                                    ? const SizedBox.shrink()
                                    : reader.next != null
                                    ? TextButton(
                                        onPressed: reader.more,
                                        child: const Text('加载更多回复'),
                                      )
                                    : Text(
                                        reader.previous == null
                                            ? '回复已全部加载'
                                            : '已到最后一页',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.mutedForeground,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: ValueListenableBuilder(
                      valueListenable: showFirstFloor,
                      builder: (context, show, _) =>
                          (show || returningToFirst) &&
                              MediaQuery.viewInsetsOf(context).bottom == 0
                          ? ScrollToTopButton(
                              tooltip: returningToFirst ? '正在读取首楼' : '回到首楼',
                              loading: returningToFirst,
                              onPressed: switching ? null : _returnToFirstFloor,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
            ForumReadingBar(
              postId: widget.id,
              composing: composing,
              onReply: returningToFirst || switching
                  ? null
                  : () => _compose(ForumWriteKind.reply),
            ),
          ],
        ),
      );
      return ReadFailureBoundary(
        error: reader.loading ? null : reader.error,
        message: reader.failedEarlier
            ? '前文加载失败，再次向前翻阅重试'
            : readFailureMessage(reader.error, pagination: true),
        onLogin: () => context.push('/me/login'),
        child: ReadRetryScroll(
          failedPage: reader.error != null,
          towardStart: reader.failedEarlier,
          loading: reader.loading,
          onRetry: reader.failedEarlier ? loadEarlier : () => reader.retry(),
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical &&
                  notification.dragDetails != null &&
                  !restoring) {
                _positionTrusted = true;
                _userScrollEpoch++;
              }
              return false;
            },
            child: ColoredBox(
              color: colors.card,
              child: SelectionArea(
                key: selectionKey,
                focusNode: selectionFocus,
                contextMenuBuilder: _selectionMenu,
                child: SelectionContainer(
                  delegate: selectionDelegate,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Offstage(
                          offstage:
                              restoring &&
                              (!_hasPresentedContent || _heldFrame != null),
                          child: RepaintBoundary(
                            key: _contentBoundary,
                            child: content,
                          ),
                        ),
                      ),
                      if (_heldFrame case final frame?)
                        Positioned.fill(
                          child: ExcludeSemantics(
                            child: RawImage(
                              key: const ValueKey('reader-held-frame'),
                              image: frame,
                              fit: BoxFit.fill,
                            ),
                          ),
                        ),
                      if (restoring && !_hasPresentedContent)
                        const Center(
                          child: SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: '正在恢复阅读位置',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  Widget _width(Widget child, {Key? key}) => Center(
    key: key,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
