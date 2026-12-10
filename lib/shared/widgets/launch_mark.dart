import 'package:material_ui/material_ui.dart';

import 'launch_mark_points.dart';

/// The native animation's final artwork, also shown after an interrupted launch.
class LaunchMark extends StatelessWidget {
  const LaunchMark({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '正在启动',
    image: true,
    child: SizedBox.square(
      dimension: 288,
      child: CustomPaint(
        painter: _LaunchMarkPainter(Theme.of(context).colorScheme.primary),
      ),
    ),
  );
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
