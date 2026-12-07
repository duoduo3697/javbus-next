import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../../shared/data/forum_models.dart';

import '../../shared/widgets/app_menu.dart';
import '../../shared/data/catalog.dart';
import '../auth/auth_repository.dart';
import 'site_post_repository.dart';

class PostEntry extends ConsumerWidget {
  const PostEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    heightFactor: 1,
    child: Semantics(
      button: true,
      label: '发帖',
      child: Tooltip(
        message: '发帖',
        excludeFromSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => choosePostBoard(context, ref),
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.theme.colors.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  FLucideIcons.plus,
                  size: 22,
                  color: context.theme.colors.primaryForeground,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> choosePostBoard(BuildContext context, WidgetRef ref) =>
    _choosePostBoard(context, ref);

Future<void> checkPostAccess(
  BuildContext context,
  WidgetRef ref,
  ForumBoard board,
) => _choosePostBoard(context, ref, initialBoard: board);

Future<void> _choosePostBoard(
  BuildContext context,
  WidgetRef ref, {
  ForumBoard? initialBoard,
}) async {
  final auth = ref.read(authRepositoryProvider),
      router = GoRouter.of(context),
      navigator = Navigator.of(context, rootNavigator: true),
      route = ModalRoute.of(context);
  final owner = auth?.user?.owner,
      revision = auth?.revision,
      location = router.routeInformationProvider.value.uri;
  final form = await showAppMenu<SitePostForm>(
    context,
    anchor: context,
    label: '发帖板块',
    builder: (_) => _PostBoardMenu(initialBoard: initialBoard),
  );
  if (form == null ||
      !navigator.mounted ||
      route?.isActive != true ||
      router.routeInformationProvider.value.uri != location ||
      auth?.user?.owner != owner ||
      auth?.revision != revision) {
    return;
  }
  router.push('/forum/compose/${form.board.id}', extra: form);
}

class _PostBoardMenu extends ConsumerStatefulWidget {
  const _PostBoardMenu({this.initialBoard});
  final ForumBoard? initialBoard;
  @override
  ConsumerState<_PostBoardMenu> createState() => _PostBoardMenuState();
}

class _PostBoardMenuState extends ConsumerState<_PostBoardMenu> {
  ForumBoard? busy;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.initialBoard != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) select(widget.initialBoard!);
      });
    }
  }

  Future<void> select(ForumBoard board) async {
    if (busy != null) return;
    final auth = ref.read(authRepositoryProvider),
        repository = ref.read(sitePostProvider);
    final revision = auth?.revision, owner = auth?.user?.owner;
    setState(() {
      busy = board;
      error = null;
    });
    try {
      if (repository == null) {
        throw const CatalogFailure('登录后才能发帖');
      }
      final form = await repository.prepare(board);
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          auth?.revision == revision &&
          auth?.user?.owner == owner) {
        Navigator.pop(context, form);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is CatalogFailure ? e.message : '暂时无法读取发帖权限，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => AppMenuList<ForumBoard>(
    onSelected: select,
    error: error,
    items: [
      for (final board in ForumBoard.values)
        AppMenuItem(
          value: board,
          label: busy == board ? '正在读取权限…' : board.label,
          enabled: busy == null,
          icon: switch (board) {
            ForumBoard.discussion => FLucideIcons.messagesSquare,
            ForumBoard.help => FLucideIcons.circleHelp,
            ForumBoard.suggestions => FLucideIcons.messageSquare,
          },
          trailing: FLucideIcons.chevronRight,
        ),
    ],
  );
}
