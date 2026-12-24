import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/local_store.dart';
import '../../shared/data/platform_actions.dart';
import '../../shared/state/app_state.dart';
import 'forum_image_status.dart';

class ImagePostSource {
  const ImagePostSource({
    required this.id,
    required this.title,
    required this.author,
    this.published,
  });
  final String id, title, author;
  final String? published;
}

class SavedPostImage {
  const SavedPostImage({
    required this.file,
    required this.url,
    required this.post,
    required this.collected,
  });
  final String file, url;
  final ImagePostSource post;
  final DateTime collected;
  Map<String, Object?> toJson() => {
    'file': file,
    'url': url,
    'post': post.id,
    'title': post.title,
    'author': post.author,
    'published': post.published,
    'collected': collected.toIso8601String(),
  };
  factory SavedPostImage.fromJson(Map<String, dynamic> j) {
    final file = j['file'] as String;
    if (!RegExp(r'^[a-f0-9]{32}\.(png|jpg|gif|webp|bmp)$').hasMatch(file)) {
      throw const FormatException('Invalid image file');
    }
    return SavedPostImage(
      file: file,
      url: j['url'] as String,
      post: ImagePostSource(
        id: j['post'] as String,
        title: j['title'] as String,
        author: j['author'] as String,
        published: j['published'] as String?,
      ),
      collected: DateTime.parse(j['collected'] as String),
    );
  }
}

String originalImageExtension(Uint8List bytes) {
  bool starts(List<int> signature) =>
      bytes.length >= signature.length &&
      List.generate(
        signature.length,
        (i) => bytes[i] == signature[i],
      ).every((b) => b);
  if (starts([137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
  if (starts([255, 216, 255])) return 'jpg';
  if (starts([71, 73, 70, 56, 55, 97]) || starts([71, 73, 70, 56, 57, 97])) {
    return 'gif';
  }
  if (bytes.length >= 12 &&
      ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
      ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
    return 'webp';
  }
  if (starts([66, 77])) return 'bmp';
  throw const FormatException('不支持的图片格式');
}

final savedImagesRepositoryProvider = Provider(
  (ref) => SavedImagesRepository(
    ref.read(localStoreProvider),
    () async =>
        Directory(await ref.read(platformActionsProvider).imageDirectory()),
  ),
);
final savedImagesProvider = FutureProvider.autoDispose
    .family<List<SavedPostImage>, String>(
      (ref, owner) => ref.read(savedImagesRepositoryProvider).list(owner),
    );

class SavedImagesRepository {
  SavedImagesRepository(this.store, this.directory);
  final LocalStore store;
  final Future<Directory> Function() directory;
  Future<void> _pending = Future.value();
  final _reuse = <String, Future<Map<String, SavedPostImage>>>{};
  Future<Map<String, SavedPostImage>> _byUrl(String owner) async {
    final images = await list(owner);
    return {for (final image in images.reversed) image.url: image};
  }

  Future<Uint8List?> bytesForUrl(String owner, String url) async {
    try {
      final images = await (_reuse[owner] ??= _byUrl(owner));
      final image = images[url];
      if (image == null) return null;
      return await (await file(owner, image)).readAsBytes();
    } on Object {
      _reuse.remove(owner);
      return null;
    }
  }

  String _scope(String owner) =>
      base64Url.encode(utf8.encode(owner)).replaceAll('=', '');
  String _prefix(String owner) => 'saved-images/${_scope(owner)}/';
  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _pending.then((_) => task());
    _pending = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<File>> files(String owner, List<SavedPostImage> images) async {
    final root = '${(await directory()).path}/${_scope(owner)}';
    return [for (final image in images) File('$root/${image.file}')];
  }

  Future<File> file(String owner, SavedPostImage image) async =>
      (await files(owner, [image])).single;
  Future<List<SavedPostImage>> list(String owner) async {
    final result = <SavedPostImage>[];
    for (final entry in (await store.records(_prefix(owner))).entries) {
      final image = SavedPostImage.fromJson(
        jsonDecode(entry.value) as Map<String, dynamic>,
      );
      if (entry.key != '${_prefix(owner)}${image.file}') {
        throw const FormatException('Invalid image record');
      }
      result.add(image);
    }
    return result..sort((a, b) => b.collected.compareTo(a.collected));
  }

  Future<SavedPostImage> add(
    String owner,
    ImagePostSource post,
    String url,
    Uint8List bytes,
  ) => _serial(() async {
    _reuse.remove(owner);
    if (isRemovedForumImage(url, bytes)) throw const RemovedForumImage();
    final existing = (await list(owner))
        .where((i) => i.post.id == post.id && i.url == url)
        .firstOrNull;
    if (existing != null && await (await file(owner, existing)).exists()) {
      return existing;
    }
    final extension = originalImageExtension(bytes);
    final random = Random.secure();
    final name =
        '${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}.$extension';
    final image = SavedPostImage(
      file: name,
      url: url,
      post: post,
      collected: DateTime.now(),
    );
    final target = await file(owner, image),
        temporary = File('${target.path}.part');
    await target.parent.create(recursive: true);
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
      await store.writeRecord(
        '${_prefix(owner)}$name',
        jsonEncode(image.toJson()),
      );
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      if (await target.exists()) await target.delete();
      rethrow;
    }
    if (existing != null) {
      await store.writeRecord('${_prefix(owner)}${existing.file}', null);
    }
    _reuse.remove(owner);
    return image;
  });
  Future<void> remove(String owner, SavedPostImage image) => _serial(() async {
    _reuse.remove(owner);
    final target = await file(owner, image);
    final tombstone = File('${target.path}.removed');
    final exists = await target.exists();
    if (exists) await target.rename(tombstone.path);
    try {
      await store.writeRecord('${_prefix(owner)}${image.file}', null);
    } catch (_) {
      if (exists) await tombstone.rename(target.path);
      rethrow;
    }
    if (exists) await tombstone.delete();
    _reuse.remove(owner);
  });
}
