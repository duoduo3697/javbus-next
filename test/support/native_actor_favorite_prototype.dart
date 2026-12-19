// Layout proposal only. Use an isolated applicationId, never the signed-in app.
// The actor heading is illustrative; works are explicit placeholders.
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jnext/app/launch_ready.dart';
import 'package:jnext/app/scroll_behavior.dart';
import 'package:jnext/app/theme.dart';
import 'package:jnext/shared/widgets/movie_cards.dart';

void main() => runApp(const LaunchReady(child: ActorFavoritePrototype()));

class ActorFavoritePrototype extends StatefulWidget {
  const ActorFavoritePrototype({super.key});
  @override
  State<ActorFavoritePrototype> createState() => _ActorFavoritePrototypeState();
}

class _ActorFavoritePrototypeState extends State<ActorFavoritePrototype> {
  bool dark = false, selected = false;

  @override
  Widget build(BuildContext context) {
    final theme = dark ? AppTheme.dark : AppTheme.light;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.material(theme),
      scrollBehavior: appScrollBehavior,
      builder: (_, child) => FTheme(data: theme, child: child!),
      home: Builder(
        builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            systemNavigationBarIconBrightness: dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: SystemNavigator.pop),
              actions: [
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip: '筛选影片',
                    onPressed: () {},
                    icon: const Icon(FLucideIcons.slidersHorizontal),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
            body: LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final wide = constraints.maxWidth >= 840 * scale;
                final profile = _Profile(
                  sidebar: wide,
                  selected: selected,
                  onToggle: () => setState(() => selected = !selected),
                  onTheme: () => setState(() => dark = !dark),
                );
                final grid = _Works(profile: wide ? null : profile);
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1200),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(width: 224, child: profile),
                              VerticalDivider(
                                width: 1,
                                color: context.theme.colors.border,
                              ),
                              Expanded(child: grid),
                            ],
                          )
                        : grid,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Profile extends StatelessWidget {
  const _Profile({
    required this.sidebar,
    required this.selected,
    required this.onToggle,
    required this.onTheme,
  });
  final bool sidebar, selected;
  final VoidCallback onToggle, onTheme;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final portrait = GestureDetector(
      onLongPress: onTheme,
      child: SizedBox.square(
        dimension: 80,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.muted,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(FLucideIcons.userRound, color: colors.mutedForeground),
        ),
      ),
    );
    final nameAndFavorite = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Flexible(
          child: Text(
            '星乃莉子',
            style: TextStyle(
              fontSize: 24,
              height: 1.3,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: selected ? '取消收藏' : '收藏',
            onPressed: onToggle,
            icon: Icon(
              selected ? Icons.favorite : Icons.favorite_border,
              size: 20,
              color: selected ? colors.primary : colors.foreground,
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(20),
      child: sidebar
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [portrait, const SizedBox(height: 12), nameAndFavorite],
            )
          : Row(
              children: [
                portrait,
                const SizedBox(width: 16),
                Expanded(child: nameAndFavorite),
              ],
            ),
    );
  }
}

class _Works extends StatelessWidget {
  const _Works({this.profile});
  final Widget? profile;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final contents = [
        for (var i = 1; i <= 12; i++)
          MovieCardContent(title: '影片占位 ${i.toString().padLeft(2, '0')}'),
      ];
      final metrics = MovieGridMetrics(
        context,
        constraints.maxWidth,
        MovieCardSize.medium,
        contents: contents,
      );
      return CustomScrollView(
        slivers: [
          if (profile != null) SliverToBoxAdapter(child: profile!),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Text(
                '出演作品',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            sliver: SliverGrid.builder(
              gridDelegate: metrics.delegate,
              itemCount: contents.length,
              itemBuilder: (context, i) => MovieCard(
                id: 'prototype:$i',
                content: contents[i],
                onTap: () {},
                poster: ColoredBox(
                  color: context.theme.colors.muted,
                  child: Icon(
                    FLucideIcons.film,
                    size: 28,
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
