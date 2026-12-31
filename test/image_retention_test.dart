import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jnext/features/forum/forum_images.dart';
import 'package:jnext/features/auth/auth_repository.dart';
import 'package:jnext/features/profile/profile_repository.dart';
import 'package:jnext/shared/widgets/catalog_image_provider.dart';
import 'package:jnext/shared/widgets/image_retention.dart';

import 'auth_test.dart' show FakeSite, MemorySession, authenticated;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'memory pressure drops dormant bytes without reloading visible images',
    () async {
      var loads = 0;
      final container = ProviderContainer(
        overrides: [
          catalogMediaLoaderProvider.overrideWithValue((_, _, _) async {
            loads++;
            return Uint8List(16);
          }),
        ],
      );
      addTearDown(container.dispose);
      final cache = container.read(imageRetentionProvider);
      final dormant = catalogImageProvider((
        url: 'https://images.example.test/one',
        referer: 'https://example.test/',
      ));
      final visible = catalogImageProvider((
        url: 'https://images.example.test/two',
        referer: 'https://example.test/',
      ));
      final first = container.listen(dormant, (_, _) {});
      await container.read(dormant.future);
      first.close();
      final second = container.listen(visible, (_, _) {});
      final bytes = await container.read(visible.future);
      await container.pump();
      expect(cache.bytes, 32);
      TestWidgetsFlutterBinding.instance.handleMemoryPressure();
      await container.pump();
      expect(cache.bytes, 0);
      expect(container.read(dormant.exists), isFalse);
      expect(await container.read(visible.future), same(bytes));
      expect(loads, 2);
      second.close();
      await container.pump();
      expect(cache.bytes, 16);
      TestWidgetsFlutterBinding.instance.handleMemoryPressure();
      await container.pump();
      expect(container.read(visible.exists), isFalse);
    },
  );

  test('session expiry releases retained private image bytes', () async {
    final auth = await authenticated(FakeSite(), MemorySession());
    addTearDown(auth.dispose);
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        forumMediaLoaderProvider.overrideWithValue(
          (_, _, _) async => Uint8List(6),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(profileProvider.future);
    final source = forumImageProvider((
      url: 'https://images.example.test/private',
      referer: 'https://www.javbus.com/forum/',
      owner: auth.user!.owner,
    ));
    final sub = container.listen(source, (_, _) {});
    await container.read(source.future);
    sub.close();
    await container.pump();
    expect(container.read(imageRetentionProvider).bytes, 6);
    auth.expire();
    await container.pump();
    expect(container.read(imageRetentionProvider).bytes, 0);
  });
  test('compressed cache enforces byte/count limits and releases least recently used', () {
    final released = <String>[];
    final cache = ImageRetention(maxBytes: 10, maxEntries: 2);
    cache.retain('a', 6, () => released.add('a'));
    cache.retain('b', 4, () => released.add('b'));
    cache.touch('a');
    cache.retain('c', 4, () => released.add('c'));
    expect(released, ['b']);
    expect(cache.bytes, 10);
    cache.clear();
    expect(released, ['b', 'a', 'c']);
    expect(cache.bytes, 0);
    cache.retain('large', 11, () => released.add('large'));
    expect(cache.bytes, 0);
    expect(released.last, 'large');
  });

  test('a multi-GIF floor fits the bounded cache and reuses every download after leaving the viewport', () async {
    var loads = 0;
    final sizes = [10541937, 7383936, 6774747, 8751326, 7497588];
    final container = ProviderContainer(
      overrides: [
        forumMediaLoaderProvider.overrideWithValue((uri, _, _) async {
          loads++;
          return Uint8List(sizes[int.parse(uri.pathSegments.last)]);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(profileProvider.future);
    final images = [
      for (var i = 0; i < sizes.length; i++)
        forumImageProvider((
          url: 'https://images.example.test/$i',
          referer: 'https://www.javbus.com/forum/',
          owner: 'javbus:guest',
        )),
    ];
    final visible = [
      for (final image in images) container.listen(image, (_, _) {}),
    ];
    for (final image in images) {
      await container.read(image.future);
    }
    for (final sub in visible) {
      sub.close();
    }
    await container.pump();
    for (final image in images.reversed) {
      final returned = container.listen(image, (_, _) {});
      await container.read(image.future);
      returned.close();
    }
    expect(loads, sizes.length);
    final cache = container.read(imageRetentionProvider);
    expect(cache.bytes, sizes.reduce((a, b) => a + b));
    expect(cache.bytes, lessThanOrEqualTo(cache.maxBytes));
  });

  for (final public in [false, true]) {
    test(
      '$public: a visible image evicted by pressure becomes recent again when scrolling offscreen',
      () async {
        var loads = 0;
        final cache = ImageRetention(maxBytes: 10, maxEntries: 2);
        final container = ProviderContainer(
          overrides: [
            imageRetentionProvider.overrideWithValue(cache),
            catalogMediaLoaderProvider.overrideWithValue((_, _, _) async {
              loads++;
              return Uint8List(6);
            }),
            forumMediaLoaderProvider.overrideWithValue((_, _, _) async {
              loads++;
              return Uint8List(6);
            }),
          ],
        );
        addTearDown(container.dispose);
        await container.read(profileProvider.future);
        final image = public
            ? catalogImageProvider((
                url: 'https://images.example.test/animated',
                referer: 'https://www.javbus.com/forum/',
              ))
            : forumImageProvider((
                url: 'https://images.example.test/animated',
                referer: 'https://www.javbus.com/forum/',
                owner: 'javbus:guest',
              ));
        final visible = container.listen(image, (_, _) {});
        await container.read(image.future);
        cache.retain('another-visible-image', 6, () {});
        expect(cache.bytes, 6);
        visible.close();
        await container.pump();
        final returned = container.listen(image, (_, _) {});
        await container.read(image.future);
        expect(loads, 1);
        expect(cache.bytes, lessThanOrEqualTo(10));
        returned.close();
        await container.pump();
        cache.clear();
        await container.pump();
        final afterClear = container.listen(image, (_, _) {});
        await container.read(image.future);
        expect(loads, 2);
        afterClear.close();
      },
    );
  }

  test(
    'offscreen public/forum consumers reuse bytes until LRU pressure or clear',
    () async {
      var publicLoads = 0, forumLoads = 0;
      final cache = ImageRetention(maxBytes: 10, maxEntries: 1);
      final container = ProviderContainer(
        overrides: [
          imageRetentionProvider.overrideWithValue(cache),
          catalogMediaLoaderProvider.overrideWithValue((_, _, _) async {
            publicLoads++;
            return Uint8List(6);
          }),
          forumMediaLoaderProvider.overrideWithValue((_, _, _) async {
            forumLoads++;
            return Uint8List(6);
          }),
        ],
      );
      addTearDown(container.dispose);
      await container.read(profileProvider.future);
      final public = catalogImageProvider((
        url: 'https://images.example.test/a',
        referer: 'https://www.javbus.com/',
      ));
      final forum = forumImageProvider((
        url: 'https://images.example.test/b',
        referer: 'https://www.javbus.com/forum/',
        owner: 'javbus:guest',
      ));
      var sub = container.listen(public, (_, _) {});
      await container.read(public.future);
      sub.close();
      await container.pump();
      sub = container.listen(public, (_, _) {});
      await container.read(public.future);
      expect(publicLoads, 1);
      sub.close();
      await container.pump();
      final post = container.listen(forum, (_, _) {});
      await container.read(forum.future);
      post.close();
      await container.pump();
      final again = container.listen(forum, (_, _) {});
      await container.read(forum.future);
      expect(forumLoads, 1);
      again.close();
      await container.pump();
      sub = container.listen(public, (_, _) {});
      await container.read(public.future);
      expect(publicLoads, 2);
      sub.close();
      await container.pump();
      cache.clear();
      await container.pump();
      sub = container.listen(public, (_, _) {});
      await container.read(public.future);
      expect(publicLoads, 3);
      sub.close();
    },
  );
}
