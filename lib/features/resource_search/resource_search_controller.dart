import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../shared/data/catalog.dart';
import '../../shared/data/magnet_link.dart';
import 'resource_search_models.dart';
import 'resource_search_repository.dart';

class ResourceLane {
  ResourceLane(this.site, List<String> queries) : queries = [...queries];
  final ResourceSite site;
  final List<String> queries;
  final List<({ResourceCandidate item, ResourceMatch match})> pending = [];
  final Set<String> fingerprints = {};
  final Set<String> resolved = {};
  final List<({ResourceCandidate item, ResourceMatch match})> failedDetails =
      [];
  final Set<String> visitedPages = {};
  int queryIndex = 0;
  int excluded = 0;
  bool busy = false, suspect = false, uncertainEmpty = false;
  Object? error;
  Uri? current, next;
  // Unconsumed requests survive failure; retries don't re-read successful pages.
  bool newQuery = true;
  bool get hasMore =>
      !suspect &&
      (pending.isNotEmpty || next != null || queryIndex < queries.length);
}

class AggregatedResource {
  AggregatedResource(this.resource, this.match, ResourceCandidate candidate)
    : records = [candidate];
  final MovieResource resource;
  ResourceMatch match;
  final List<ResourceCandidate> records;
  Set<ResourceSite> get sources => records.map((r) => r.site).toSet();
}

/// One controller per visible detail. No background crawling or cross-account state.
class ResourceSearchController extends ChangeNotifier {
  ResourceSearchController(this.repository, CatalogItem movie)
    : query = ResourceQuery(movie) {
    lanes = [
      for (final site in ResourceSite.values)
        ResourceLane(site, query.initialQueries),
    ];
  }
  final ResourceSearchRepository repository;
  final ResourceQuery query;
  late final List<ResourceLane> lanes;
  final CancelToken _cancel = CancelToken();
  final Map<String, AggregatedResource> _results = {};
  bool _disposed = false, _started = false;
  List<AggregatedResource> get visibleResults => results
      .where((r) => r.match != ResourceMatch.title || query.code == null)
      .toList();
  bool get busy => lanes.any((l) => l.busy);
  bool get hasMore => lanes.any((l) => l.hasMore && l.error == null);
  bool get hasFailures => lanes.any((l) => l.error != null);
  List<AggregatedResource> get results {
    final result = _results.values.toList();
    // Stable insertion order within relevance tiers; late arrivals don't reshuffle a tier.
    final order = {for (final (i, r) in result.indexed) r: i};
    result.sort((a, b) {
      final match = a.match.index.compareTo(b.match.index);
      return match != 0 ? match : order[a]!.compareTo(order[b]!);
    });
    return result;
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    await Future.wait(
      lanes.map((lane) async {
        await _advance(lane);
        if (_disposed || lane.error != null || query.expandedQueries.isEmpty) {
          return;
        }
        final found = visibleResults.any((r) => r.sources.contains(lane.site));
        if (found) return;
        // One automatic title fallback; no automatic crawl of result pages.
        lane.queryIndex = lane.queries.length;
        lane.queries.addAll(
          query.expandedQueries.where((q) => !lane.queries.contains(q)),
        );
        lane.next = null;
        lane.newQuery = true;
        lane.suspect = false;
        await _advance(lane);
      }),
    );
  }

  Future<void> more() async {
    if (busy || _disposed) return;
    await Future.wait(
      lanes.where((l) => l.error == null && l.hasMore).map(_advance),
    );
  }

  Future<void> retry() async {
    if (busy || _disposed) return;
    final failed = lanes.where((l) => l.error != null).toList();
    for (final lane in failed) {
      lane.pending.addAll(lane.failedDetails);
      lane.failedDetails.clear();
    }
    await Future.wait(failed.map(_advance));
  }

  Future<({String? magnet, String? identity, Object? error})> _resolve(
    ResourceCandidate item,
    Uri referer,
  ) async {
    try {
      final magnet = await repository.resolve(item, referer, _cancel);
      final identity = magnetIdentity(magnet);
      if (identity == null) {
        throw const CatalogFailure(
          '资源磁力标识无效',
          kind: CatalogFailureKind.malformed,
        );
      }
      return (magnet: magnet, identity: identity, error: null);
    } catch (error) {
      return (magnet: null, identity: null, error: error);
    }
  }

  Future<void> _advance(ResourceLane lane) async {
    if (_disposed || lane.busy) return;
    lane.busy = true;
    lane.error = null;
    _emit();
    var pageBudget = 3, detailBudget = 8;
    var resolvedAny = false;
    try {
      while (!_disposed && !lane.suspect) {
        while (lane.pending.isNotEmpty && !_disposed) {
          // Only two detail requests per source at once. Drain both before
          // scheduling more, and publish results in the original site order.
          final batch = <({ResourceCandidate item, ResourceMatch match})>[];
          while (lane.pending.isNotEmpty && batch.length < 2) {
            final candidate = lane.pending.first;
            if (lane.resolved.contains(candidate.item.id) ||
                batch.any((e) => e.item.id == candidate.item.id)) {
              lane.pending.removeAt(0);
              continue;
            }
            if (candidate.item.magnet == null) {
              if (detailBudget == 0) break;
              detailBudget--;
            }
            batch.add(lane.pending.removeAt(0));
          }
          if (batch.isEmpty) {
            if (lane.pending.isNotEmpty) return;
            break;
          }
          final results = await Future.wait([
            for (final c in batch) _resolve(c.item, lane.current!),
          ]);
          if (_disposed) return;
          var stop = false;
          for (final (index, candidate) in batch.indexed) {
            final result = results[index];
            if (result.error case final error?) {
              lane.error = error;
              lane.failedDetails.add(candidate);
              if (error is CatalogFailure &&
                  const [
                    CatalogFailureKind.rateLimited,
                    CatalogFailureKind.verification,
                    CatalogFailureKind.denied,
                  ].contains(error.kind)) {
                stop = true;
              }
              continue;
            }
            final magnet = result.magnet!;
            final identity = result.identity!;
            final existing = _results[identity];
            if (existing == null) {
              _results[identity] = AggregatedResource(
                candidate.item.resource(magnet),
                candidate.match,
                candidate.item,
              );
            } else {
              if (!existing.records.any(
                (r) =>
                    r.site == candidate.item.site && r.id == candidate.item.id,
              )) {
                existing.records.add(candidate.item);
              }
              if (candidate.match.index < existing.match.index) {
                existing.match = candidate.match;
              }
            }
            resolvedAny = true;
            lane.resolved.add(candidate.item.id);
          }
          _emit();
          if (stop) return;
        }
        if (resolvedAny ||
            lane.failedDetails.isNotEmpty ||
            _disposed ||
            pageBudget-- <= 0) {
          return;
        }
        if (lane.newQuery) {
          if (lane.queryIndex >= lane.queries.length) return;
          lane.current = await repository.searchUri(
            lane.site,
            lane.queries[lane.queryIndex],
            _cancel,
            broad: lane.site == ResourceSite.kitty && lane.queryIndex >= 2,
          );
          if (_disposed) return;
          lane.newQuery = false;
        }
        final uri = lane.next ?? lane.current;
        if (uri == null) return;
        if (lane.visitedPages.contains(uri.toString())) {
          lane.next = null;
          lane.queryIndex++;
          lane.newQuery = true;
          continue;
        }
        final page = await repository.search(lane.site, uri, _cancel);
        if (_disposed) return;
        final fingerprint = page.items.map((i) => i.id).toSet().toList()
          ..sort();
        final signature = fingerprint.join('|');
        final repeated =
            signature.isNotEmpty && !lane.fingerprints.add(signature);
        lane.visitedPages.add(uri.toString());
        lane.current = uri;
        lane.uncertainEmpty =
            lane.uncertainEmpty || (page.items.isEmpty && !page.explicitEmpty);
        var matches = 0;
        final queued = <String>{};
        for (final item in page.items) {
          final match = query.match(item);
          if (match == null ||
              (match == ResourceMatch.title && query.code != null)) {
            lane.excluded++;
            continue;
          }
          matches++;
          if (!lane.resolved.contains(item.id) && queued.add(item.id)) {
            lane.pending.add((item: item, match: match));
          }
        }
        // A repeated unfiltered response must never cause an unbounded crawl.
        lane.suspect = repeated && matches == 0 && page.items.isNotEmpty;
        final unreliable =
            lane.site == ResourceSite.u9 || lane.site == ResourceSite.u3;
        lane.next = repeated || (matches == 0 && unreliable) ? null : page.next;
        if (lane.next == null) {
          lane.queryIndex++;
          lane.newQuery = true;
        }
        // Resolve confirmed matches even if the response as a whole is suspect.
        if (lane.pending.isNotEmpty) continue;
        if (lane.suspect) return;
        // No related rows: try another spelling, never scan unrelated next pages.
        if (matches == 0 && lane.next == null) continue;
        return;
      }
    } catch (error) {
      if (!_disposed) lane.error = error;
    } finally {
      lane.busy = false;
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel.cancel('detail closed');
    super.dispose();
  }
}
