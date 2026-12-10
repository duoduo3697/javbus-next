import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/scroll_to_top.dart';
import 'package:jnext/shared/widgets/content_widgets.dart';

Future<void> mount(
  WidgetTester tester,
  Widget child, {
  bool reduced = false,
  double keyboard = 0,
}) async {
  tester.view.physicalSize = const Size(1000, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.material(AppTheme.light),
      home: FTheme(
        data: AppTheme.light,
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(1000, 800),
            disableAnimations: reduced,
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Widget list(ScrollController controller, {int count = 100}) => ListView.builder(
  controller: controller,
  padding: const EdgeInsets.only(bottom: 80),
  itemExtent: 80,
  itemCount: count,
  itemBuilder: (_, i) => Text('条目 $i'),
);

class KeptList extends StatefulWidget {
  const KeptList(this.name, {super.key});
  final String name;
  @override
  State<KeptList> createState() => _KeptListState();
}

class _KeptListState extends State<KeptList>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ScrollToTop(
      child: ListView.builder(
        itemCount: 100,
        itemExtent: 80,
        itemBuilder: (_, i) => Text('${widget.name} $i'),
      ),
    );
  }
}

void main() {
  testWidgets(
    'post surface places one button beyond the centered list in the viewport corner',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await mount(
        tester,
        PostListSurface(child: ScrollToTop(child: list(controller))),
      );
      controller.jumpTo(2400);
      await tester.pumpAndSettle();
      expect(find.byTooltip('回到顶部'), findsOneWidget);
      final button = tester.getRect(find.byType(ScrollToTopButton));
      final content = tester.getRect(find.byType(ListView));
      expect(button.right, closeTo(984, 1));
      expect(button.right, greaterThan(content.right));
      await tester.tap(find.byTooltip('回到顶部'));
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('returning a nested tab preserves the other tab position', (
    tester,
  ) async {
    final key = GlobalKey<NestedScrollViewState>();
    await mount(
      tester,
      DefaultTabController(
        length: 2,
        child: NestedScrollView(
          key: key,
          headerSliverBuilder: (_, _) => [
            const SliverToBoxAdapter(
              child: SizedBox(height: 240, child: Text('资料头部')),
            ),
          ],
          body: const TabBarView(children: [KeptList('甲'), KeptList('乙')]),
        ),
      ),
    );
    final tabs = DefaultTabController.of(
      tester.element(find.byType(TabBarView)),
    );
    await tester.drag(find.text('甲 5'), const Offset(0, -2400));
    await tester.pumpAndSettle();
    tabs.animateTo(1);
    await tester.pumpAndSettle();
    await tester.drag(find.text('乙 5'), const Offset(0, -2500));
    await tester.pumpAndSettle();
    final inactive = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(KeptList).last,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final offset = inactive.pixels;
    tabs.animateTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('回到顶部'));
    await tester.pumpAndSettle();
    expect(key.currentState!.outerController.offset, 0);
    expect(find.text('甲 0').hitTestable(), findsOneWidget);
    expect(inactive.pixels, offset);
    tabs.animateTo(1);
    await tester.pumpAndSettle();
    expect(inactive.pixels, offset);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'two-screen threshold, hit target, semantics and returning without refresh',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var refreshes = 0;
      await mount(
        tester,
        ScrollToTop(
          child: RefreshIndicator(
            onRefresh: () async {
              refreshes++;
            },
            child: list(controller),
          ),
        ),
      );
      final button = find.byTooltip('回到顶部');
      expect(button, findsNothing);
      controller.jumpTo(1599);
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      controller.jumpTo(1601);
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      expect(tester.getSize(button), const Size(48, 48));
      expect(
        tester.getSize(
          find.descendant(
            of: find.byType(ScrollToTopButton),
            matching: find.byType(Ink),
          ),
        ),
        const Size(40, 40),
      );
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: button, matching: find.byType(Icon)),
            )
            .size,
        18,
      );
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(button),
        matchesSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          tooltip: '回到顶部',
          isFocusable: true,
          hasFocusAction: true,
        ),
      );
      semantics.dispose();
      await tester.tapAt(tester.getTopLeft(button) + const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(refreshes, 0);
      expect(button, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'each pane only controls its own list and restored offsets show the action',
    (tester) async {
      final left = ScrollController(initialScrollOffset: 2000),
          right = ScrollController(initialScrollOffset: 2400);
      addTearDown(left.dispose);
      addTearDown(right.dispose);
      await mount(
        tester,
        Row(
          children: [
            Expanded(child: ScrollToTop(child: list(left))),
            Expanded(child: ScrollToTop(child: list(right))),
          ],
        ),
      );
      expect(find.byTooltip('回到顶部'), findsNWidgets(2));
      await tester.tap(find.byTooltip('回到顶部').first);
      await tester.pumpAndSettle();
      expect(left.offset, 0);
      expect(right.offset, 2400);
      expect(find.byTooltip('回到顶部'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'short lists and horizontal child scrolling never expose a vertical action',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await mount(
        tester,
        ScrollToTop(
          child: ListView(
            children: [
              SizedBox(
                height: 200,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: const [SizedBox(width: 5000)],
                ),
              ),
            ],
          ),
        ),
      );
      await tester.drag(find.byType(ListView).last, const Offset(-2200, 0));
      await tester.pumpAndSettle();
      expect(find.byTooltip('回到顶部'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reduced motion returns immediately and the keyboard cannot cover the action',
    (tester) async {
      final controller = ScrollController(initialScrollOffset: 2400);
      addTearDown(controller.dispose);
      await mount(tester, ScrollToTop(child: list(controller)), reduced: true);
      await tester.tap(find.byTooltip('回到顶部'));
      expect(controller.offset, 0);
      await tester.pumpAndSettle();
      controller.jumpTo(2400);
      await tester.pumpAndSettle();
      await mount(tester, ScrollToTop(child: list(controller)), keyboard: 300);
      expect(
        tester.getBottomRight(find.byTooltip('回到顶部')).dy,
        lessThanOrEqualTo(500),
      );
      expect(controller.offset, 2400);
    },
  );

  testWidgets('nested profile list returns its header as well as its content', (
    tester,
  ) async {
    final outer = ScrollController();
    addTearDown(outer.dispose);
    await mount(
      tester,
      NestedScrollView(
        controller: outer,
        headerSliverBuilder: (_, _) => [
          const SliverToBoxAdapter(
            child: SizedBox(height: 240, child: Text('资料头部')),
          ),
        ],
        body: ScrollToTop(
          child: ListView.builder(
            itemCount: 100,
            itemExtent: 80,
            itemBuilder: (_, i) => Text('主题 $i'),
          ),
        ),
      ),
    );
    await tester.drag(find.text('主题 5'), const Offset(0, -2400));
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到顶部'), findsOneWidget);
    await tester.tap(find.byTooltip('回到顶部'));
    await tester.pumpAndSettle();
    expect(outer.offset, 0);
    expect(find.text('资料头部').hitTestable(), findsOneWidget);
    expect(find.text('主题 0').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
