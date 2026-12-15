import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart';

VoidCallback? _dismissFeedback;

/// One non-blocking notice at a time; never retain the caller's account data.
VoidCallback showAppFeedback(
  BuildContext context,
  String message, {
  IconData? icon,
  String keyName = 'app-feedback',
  Duration duration = const Duration(seconds: 3),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return () {};
  _dismissFeedback?.call();
  late OverlayEntry entry;
  var dismissed = false;
  void dismiss() {
    if (dismissed) return;
    dismissed = true;
    entry.remove();
    entry.dispose();
    if (_dismissFeedback == dismiss) _dismissFeedback = null;
  }

  final accessible = MediaQuery.maybeOf(context)?.accessibleNavigation ?? false;
  final colors = context.theme.colors;
  entry = OverlayEntry(
    builder: (context) {
      final media = MediaQuery.of(context);
      return Positioned(
        left: 16,
        right: 16,
        bottom: media.viewInsets.bottom + media.padding.bottom + 80,
        child: IgnorePointer(
          child: Center(
            child: _FeedbackLifetime(
              duration: accessible ? const Duration(seconds: 10) : duration,
              dismiss: dismiss,
              onDisposed: () {
                dismissed = true;
                if (_dismissFeedback == dismiss) _dismissFeedback = null;
              },
              child: Semantics(
                liveRegion: true,
                child: Material(
                  key: ValueKey(keyName),
                  color: colors.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: colors.border),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.min(media.size.width - 32, 360),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, size: 16, color: colors.primary),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              message,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: colors.foreground,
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
          ),
        ),
      );
    },
  );
  overlay.insert(entry);
  _dismissFeedback = dismiss;
  return dismiss;
}

class _FeedbackLifetime extends StatefulWidget {
  const _FeedbackLifetime({
    required this.duration,
    required this.dismiss,
    required this.onDisposed,
    required this.child,
  });
  final Duration duration;
  final VoidCallback dismiss, onDisposed;
  final Widget child;
  @override
  State<_FeedbackLifetime> createState() => _FeedbackLifetimeState();
}

class _FeedbackLifetimeState extends State<_FeedbackLifetime> {
  late final timer = Timer(widget.duration, widget.dismiss);
  @override
  void initState() {
    super.initState();
    timer;
  }

  @override
  void dispose() {
    timer.cancel();
    widget.onDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String readFailureMessage(
  Object? error, {
  bool partial = false,
  bool pagination = false,
}) {
  if (pagination) return '后续内容加载失败，再次上滑重试';
  final kind = error is CatalogFailure
      ? error.kind
      : CatalogFailureKind.unknown;
  return switch (kind) {
    CatalogFailureKind.timeout => partial ? '部分结果请求超时' : '请求超时，下拉重试',
    CatalogFailureKind.connection => partial ? '部分来源连接失败' : '暂时无法连接，请检查网络',
    CatalogFailureKind.login => '登录已失效，请重新登录',
    CatalogFailureKind.verification => '网站需要完成访问验证',
    CatalogFailureKind.rateLimited => '请求过于频繁，请稍后再试',
    CatalogFailureKind.malformed => '返回内容暂时无法读取',
    CatalogFailureKind.denied => '当前访问受限，请稍后再试',
    CatalogFailureKind.unavailable =>
      error is CatalogFailure ? error.message : '内容暂不可用',
    CatalogFailureKind.unknown => partial ? '部分来源暂不可用' : '加载失败，下拉重试',
  };
}

/// Only an error transition emits a toast. Rebuilds and hidden tabs are silent.
/// Account/permission recovery can remain a compact, persistent action.
class ReadFailureNotice extends StatefulWidget {
  const ReadFailureNotice({
    super.key,
    required this.error,
    this.revision,
    this.message,
    this.recovery,
    this.onLogin,
  });
  final Object error;
  final Object? revision;
  final String? message;
  final Widget? recovery;
  final VoidCallback? onLogin;
  @override
  State<ReadFailureNotice> createState() => _ReadFailureNoticeState();
}

class _ReadFailureNoticeState extends State<ReadFailureNotice> {
  Object? _announced;
  bool _scheduled = false;
  VoidCallback? _dismiss;
  @override
  void dispose() {
    _dismiss?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final token = (widget.error, widget.revision);
    if (_announced != token &&
        !_scheduled &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (!mounted ||
            !TickerMode.valuesOf(context).enabled ||
            !(ModalRoute.of(context)?.isCurrent ?? true)) {
          return;
        }
        _announced = (widget.error, widget.revision);
        _dismiss = showAppFeedback(
          context,
          widget.message ?? readFailureMessage(widget.error),
        );
      });
    }
    final login =
        widget.error is CatalogFailure &&
        (widget.error as CatalogFailure).kind == CatalogFailureKind.login;
    if (login && widget.onLogin != null) {
      return TextButton(onPressed: widget.onLogin, child: const Text('去登录'));
    }
    return widget.recovery ?? const SizedBox.shrink();
  }
}

/// A failed page retries once per NEW drag toward its failed list edge. A failure arriving during
/// an existing drag never starts a loop, including while overscrolled at bottom.
class ReadRetryScroll extends StatefulWidget {
  const ReadRetryScroll({
    super.key,
    required this.failedPage,
    this.towardStart = false,
    required this.loading,
    required this.onRetry,
    required this.child,
  });
  final bool failedPage, loading, towardStart;
  final Future<void> Function() onRetry;
  final Widget child;
  @override
  State<ReadRetryScroll> createState() => _ReadRetryScrollState();
}

class _ReadRetryScrollState extends State<ReadRetryScroll> {
  bool _armed = false;
  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0 ||
              notification.metrics.axis != Axis.vertical) {
            return false;
          }
          if (notification is ScrollStartNotification &&
              notification.dragDetails != null) {
            _armed = widget.failedPage && !widget.loading;
          }
          final delta = notification is ScrollUpdateNotification
              ? notification.scrollDelta
              : notification is OverscrollNotification
              ? notification.overscroll
              : null;
          if (_armed &&
              !widget.loading &&
              widget.failedPage &&
              delta != null &&
              (widget.towardStart ? delta < 0 : delta > 0) &&
              (widget.towardStart
                  ? notification.metrics.extentBefore < 160
                  : notification.metrics.extentAfter < 160)) {
            _armed = false;
            unawaited(widget.onRetry());
          }
          if (notification is ScrollEndNotification) _armed = false;
          return false;
        },
        child: widget.child,
      );
}

/// Keeps notices mounted outside lazy slivers so a failure is announced even
/// when the failed page footer is outside the current viewport.
class ReadFailureBoundary extends StatelessWidget {
  const ReadFailureBoundary({
    super.key,
    required this.child,
    this.error,
    this.revision,
    this.message,
    this.onLogin,
  });
  final Widget child;
  final Object? error, revision;
  final String? message;
  final VoidCallback? onLogin;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (error != null)
        ReadFailureNotice(
          error: error!,
          revision: revision,
          message: message,
          onLogin: onLogin,
        ),
      Expanded(child: child),
    ],
  );
}
