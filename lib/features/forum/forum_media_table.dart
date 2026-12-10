import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/data/forum_models.dart';

/// Source tables stay structural; only unambiguous image/link pairs reflow.
class ForumMediaTable extends StatelessWidget {
  const ForumMediaTable({
    super.key,
    required this.table,
    required this.builder,
  });
  final ForumTable table;
  final Widget Function(ForumBlock) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final items = table.indexItems;
      if (items != null) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns = ((bounds.maxWidth + 12) / (148 * scale + 12))
            .floor()
            .clamp(1, items.length);
        final width = (bounds.maxWidth - (columns - 1) * 12) / columns;
        final avatar = math.min(125.0, width * .48);
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox.square(
                      dimension: avatar,
                      child: builder(item.image),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final block in item.text) builder(block),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      }
      final placements = <_Placement>[];
      final occupied = <(int, int)>{};
      var columns = 0;
      for (var r = 0; r < table.rows.length; r++) {
        var c = 0;
        for (final cell in table.rows[r]) {
          while (List.generate(
            cell.columns,
            (i) => (r, c + i),
          ).any(occupied.contains)) {
            c++;
          }
          placements.add(_Placement(r, c, cell.rows, cell.columns));
          for (var y = r; y < r + cell.rows; y++) {
            for (var x = c; x < c + cell.columns; x++) {
              occupied.add((y, x));
            }
          }
          c += cell.columns;
          columns = math.max(columns, c);
        }
      }
      if (columns == 0) return const SizedBox.shrink();
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final cellWidth = math.max(
        120 * scale,
        math.min(220 * scale, bounds.maxWidth / math.min(columns, 3)),
      );
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: columns * cellWidth,
          child: _TableGrid(
            columns: columns,
            placements: placements,
            border: Theme.of(context).dividerColor,
            children: [
              for (final row in table.rows)
                for (final cell in row)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final block in cell.blocks) builder(block),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      );
    },
  );
}

class _Placement {
  const _Placement(this.row, this.column, this.rows, this.columns);
  final int row, column, rows, columns;
}

class _TableGrid extends MultiChildRenderObjectWidget {
  const _TableGrid({
    required this.columns,
    required this.placements,
    required this.border,
    required super.children,
  });
  final int columns;
  final List<_Placement> placements;
  final Color border;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTableGrid(columns, placements, border);
  @override
  void updateRenderObject(BuildContext context, _RenderTableGrid renderObject) {
    renderObject.update(columns, placements, border);
  }
}

class _CellData extends ContainerBoxParentData<RenderBox> {}

// Native Table has no merged cells. This small grid measures each cell once,
// preserving colspan/rowspan without a web view or a second image decode.
class _RenderTableGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CellData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CellData> {
  _RenderTableGrid(this.columns, this.placements, this.border);
  int columns;
  List<_Placement> placements;
  Color border;
  List<double> offsets = [];
  void update(int count, List<_Placement> cells, Color color) {
    columns = count;
    placements = cells;
    border = color;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CellData) child.parentData = _CellData();
  }

  List<double> _heights(
    double width,
    Size Function(RenderBox, double) measure,
  ) {
    final rows = placements.fold(0, (n, p) => math.max(n, p.row + p.rows));
    final heights = List.filled(rows, 0.0);
    var child = firstChild;
    final measured = <double>[];
    for (final p in placements) {
      final height = measure(child!, width * p.columns).height;
      measured.add(height);
      if (p.rows == 1) heights[p.row] = math.max(heights[p.row], height);
      child = childAfter(child);
    }
    for (var i = 0; i < placements.length; i++) {
      final p = placements[i];
      final sum = heights.skip(p.row).take(p.rows).fold(0.0, (a, b) => a + b);
      if (sum < measured[i]) heights[p.row + p.rows - 1] += measured[i] - sum;
    }
    return heights;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final heights = _heights(
      constraints.maxWidth / columns,
      (child, width) =>
          child.getDryLayout(BoxConstraints.tightFor(width: width)),
    );
    return constraints.constrain(
      Size(constraints.maxWidth, heights.fold(0.0, (a, b) => a + b)),
    );
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth / columns;
    final heights = _heights(width, (child, width) {
      child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      return child.size;
    });
    offsets = [0];
    for (final height in heights) {
      offsets.add(offsets.last + height);
    }
    size = constraints.constrain(Size(constraints.maxWidth, offsets.last));
    var child = firstChild;
    for (final p in placements) {
      (child!.parentData as _CellData).offset = Offset(
        p.column * width,
        offsets[p.row],
      );
      child = childAfter(child);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
    final pen = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final width = size.width / columns;
    for (final p in placements) {
      context.canvas.drawRect(
        Rect.fromLTWH(
          offset.dx + p.column * width,
          offset.dy + offsets[p.row],
          p.columns * width,
          offsets[p.row + p.rows] - offsets[p.row],
        ),
        pen,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
