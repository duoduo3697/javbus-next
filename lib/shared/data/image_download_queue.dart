import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;

/// Limit network reads after cache lookup and coalescing. Use separate
/// instances for public images and account-scoped forum images.
class ImageDownloadQueue<K extends Object> {
  ImageDownloadQueue({required this.regularLimit}) : assert(regularLimit > 0);

  final int regularLimit;
  int get _totalLimit => regularLimit + 2;
  final _waiting = <Completer<void>, K>{};
  final _priority = <K>{};
  int _active = 0;
  Timer? _settling;
  bool _closed = false;

  /// Call once per key from its auto-dispose provider. The provider counts
  /// listeners and releases priority after the final one leaves.
  void Function() prioritize(K key) {
    _priority.add(key);
    _drain();
    return () => _priority.remove(key);
  }

  bool get _regularReady => _active < regularLimit && _settling == null;

  bool _canStart(K key) =>
      _regularReady || (_active < _totalLimit && _priority.contains(key));

  Future<Uint8List> run(
    K key,
    CancelToken token,
    Future<Uint8List> Function() fetch,
  ) async {
    if (token.cancelError case final error?) throw error;
    if (_closed) throw StateError('Image downloads closed');
    if (!_canStart(key)) {
      final ready = Completer<void>();
      _waiting[ready] = key;
      token.whenCancel.then((error) {
        if (ready.isCompleted) return;
        final first = _waiting.keys.first == ready;
        _waiting.remove(ready);
        ready.completeError(error);
        if (first && _settling != null) _settle();
      });
      await ready.future;
    } else {
      _active++;
    }
    try {
      if (token.cancelError case final error?) throw error;
      if (_closed) throw StateError('Image downloads closed');
      return await fetch();
    } finally {
      _active--;
      if (!_closed && token.isCancelled && _settling == null) _settle();
      _drain();
    }
  }

  // After an interrupted download, wait briefly for the replacement row.
  // Only losing the head of the queue restarts the wait. Scrolling past
  // later rows can't keep a surviving head from getting a slot.
  void _settle() {
    _settling?.cancel();
    _settling = Timer(const Duration(milliseconds: 64), () {
      _settling = null;
      _drain();
    });
  }

  void _drain() {
    while (_active < _totalLimit && _waiting.isNotEmpty) {
      if (!_regularReady && _priority.isEmpty) return;
      final next = _waiting.entries
          .where((e) => _canStart(e.value))
          .firstOrNull;
      if (next == null) return;
      _waiting.remove(next.key);
      _active++;
      next.key.complete();
    }
  }

  void close() {
    _closed = true;
    _settling?.cancel();
    for (final ready in _waiting.keys) {
      ready.completeError(StateError('Image downloads closed'));
    }
    _waiting.clear();
  }
}
