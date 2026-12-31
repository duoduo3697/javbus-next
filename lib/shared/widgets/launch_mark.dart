import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import 'launch_mark_points.dart';

/// The native animation's final artwork, also shown after an interrupted launch.
class LaunchMark extends StatelessWidget {
  const LaunchMark({super.key, required this.mode});
  final ThemeMode mode;

  @override
  Widget build(BuildContext context) {
    final dark = switch (mode) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      ThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    final colors = dark ? AppTheme.darkColors : AppTheme.lightColors;
    // The root View supplies MediaQuery. No temporary app or navigator is needed.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: colors.background,
        child: SafeArea(
          child: Center(
            child: Semantics(
              label: '正在启动',
              image: true,
              child: SizedBox.square(
                dimension: 288,
                child: CustomPaint(painter: _LaunchMarkPainter(colors.primary)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LaunchMarkPainter extends CustomPainter {
  const _LaunchMarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 216);
    canvas.translate(108, 108);
    canvas.scale(10 / 9);
    canvas.translate(-54, -54);
    canvas.drawPath(
      Path()..addPolygon(launchMarkPoints, true),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_LaunchMarkPainter oldDelegate) =>
      color != oldDelegate.color;
}
