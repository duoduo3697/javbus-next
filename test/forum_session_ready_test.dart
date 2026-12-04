import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/forum/javbus_forum_repository.dart';

import 'auth_test.dart' show userPage, MemorySession;
import 'javbus_test.dart' show FixtureAdapter, body, client;
import 'remaining_protocol_test.dart' show authenticated;
import 'post_submit_readback_test.dart' show published;

class DelayedRoot extends FixtureAdapter {
  DelayedRoot()
    : super(
        (r) => body(r.uri.path == '/forum/' ? userPage('123') : published()),
      );
  final gate = Completer<void>();
  final started = Completer<void>();
  final paths = <String>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelled,
  ) async {
    paths.add(options.uri.path);
    if (options.uri.path == '/forum/') {
      started.complete();
      await gate.future;
    }
    return super.fetch(options, stream, cancelled);
  }
}

void main() {
  test('cached account thread requests wait for the in-flight session verification', () async {
    final adapter = DelayedRoot();
    final current = await authenticated(adapter);
    addTearDown(current.dispose);
    current.verified = false;
    final verify = current.verify(),
        thread = JavbusForumRepository(
          current.client,
          auth: current,
        ).thread('javbus:post:202');
    await adapter.started.future;
    expect(adapter.paths, ['/forum/']);
    adapter.gate.complete();
    await verify;
    expect((await thread).floors.first.authorId, '123');
    expect(adapter.paths.where((p) => p == '/forum/').length, 1);
  });
  test(
    'guest browsing is still decided by the website, without forcing a login',
    () async {
      final adapter = FixtureAdapter((r) => body(published()));
      final current = AuthRepository(
        store: MemorySession(),
        client: client(adapter),
      );
      addTearDown(current.dispose);
      expect(
        (await JavbusForumRepository(
          current.client,
          auth: current,
        ).thread('javbus:post:202')).floors.length,
        1,
      );
      expect(adapter.calls.any((r) => r.uri.path == '/forum/'), false);
    },
  );
}
