import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/catalog.dart';

enum MyContentKind { topic, reply, comment, draft }

class MyContentEntry {
  const MyContentEntry({
    required this.key,
    required this.item,
    this.body = '',
    this.time,
    this.pid,
    this.editUri,
    this.draftPage,
  });
  final String key;
  final CatalogItem item;
  final String body;
  final String? time, pid;
  final Uri? editUri;
  final int? draftPage;
}

class MyContentPageData {
  const MyContentPageData(this.items, {this.next});
  final List<MyContentEntry> items;
  final Uri? next;
}

abstract interface class MyContentRepository {
  Future<MyContentPageData> fetch(MyContentKind kind, {Uri? next});
}

final myContentRepositoryProvider = Provider<MyContentRepository?>(
  (ref) => null,
);
