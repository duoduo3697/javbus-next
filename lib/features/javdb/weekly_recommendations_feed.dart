import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/catalog.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/content_widgets.dart';
import '../../shared/widgets/filter_summary.dart';
import '../../shared/widgets/scroll_to_top.dart';
import 'supplement_catalog.dart';
import 'weekly_recommendations.dart';

class WeeklyRecommendationsFeed extends ConsumerStatefulWidget {
  const WeeklyRecommendationsFeed({
    super.key,
    required this.period,
    required this.onEdit,
    required this.onReset,
  });
  final int period;
  final VoidCallback onEdit, onReset;
  @override
  ConsumerState<WeeklyRecommendationsFeed> createState() =>
      _WeeklyRecommendationsFeedState();
}

class _WeeklyRecommendationsFeedState
    extends ConsumerState<WeeklyRecommendationsFeed>
    with AutomaticKeepAliveClientMixin {
  late final WeeklyRecommendationsController controller;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    final repository = ref.read(catalogProvider);
    controller = WeeklyRecommendationsController(
      cached: () async => repository is SupplementCatalog
          ? repository.cachedRecommendations(widget.period)
          : null,
      fetch: () async {
        if (repository is! SupplementCatalog) {
          throw const CatalogFailure('推荐暂不可用');
        }
        return repository.fetchRecommendations(widget.period);
      },
    )..restore();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ScrollToTop(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final data = controller.data;
          final items = data?.items ?? const <CatalogItem>[];
          final date =
              data?.label ??
              (widget.period == -1 ? null : '第 ${widget.period} 期');
          return ReadFailureBoundary(
            error: controller.loading ? null : controller.error,
            revision: controller.revision,
            message: readFailureMessage(
              controller.error,
              partial: data != null,
            ),
            onLogin: () => context.push('/me/supplement'),
            child: RefreshIndicator(
              onRefresh: controller.refresh,
              child: CustomScrollView(
                key: PageStorageKey(('weekly-recommendations', widget.key)),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: FilterSummary(
                      conditions: [
                        (
                          label: ['每周推荐', ?date].join(' · '),
                          onPressed: widget.onEdit,
                        ),
                      ],
                      onReset: widget.onReset,
                      showReset: widget.period != -1,
                    ),
                  ),
                  if (items.isNotEmpty) ItemGrid(items: items),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 24, 16, 40),
                      child: Center(
                        child: controller.loading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : controller.error != null
                            ? const SizedBox.shrink()
                            : items.isEmpty
                            ? const StatusView(message: '本期暂无可展示的影片')
                            : Text(
                                '已经到底了',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.theme.colors.mutedForeground,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
