import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/pptx_models.dart';
import 'shape_paint.dart';
import 'text_layout.dart';

/// Tabela DrawingML: colunas pela grade, linhas com altura mínima que
/// crescem para caber o texto, células mescladas, bordas e preenchimentos.
class PptxTableView extends StatelessWidget {
  final TableElement table;
  final PresentationData pres;
  final double width;
  final double height;

  const PptxTableView({
    super.key,
    required this.table,
    required this.pres,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final rows = table.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final nCols = math.max(
      table.colWidthsEmu.length,
      rows.fold<int>(0, (m, r) => math.max(m, r.cells.length)),
    );
    var colWidths = [
      for (var c = 0; c < nCols; c++)
        c < table.colWidthsEmu.length
            ? pres.emuToPx(table.colWidthsEmu[c])
            : width / nCols,
    ];
    final total = colWidths.fold<double>(0, (s, w) => s + w);
    if (total <= 0) colWidths = List.filled(nCols, width / nCols);

    final cells = <_CellInfo>[];
    final text = PptxTextLayout(pres);
    final children = <Widget>[];
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      for (var c = 0; c < row.cells.length && c < nCols; c++) {
        final cell = row.cells[c];
        if (cell.hMerge || cell.vMerge) continue;
        final span = cell.gridSpan.clamp(1, nCols - c);
        final rowSpan = cell.rowSpan.clamp(1, rows.length - r);
        final w = colWidths.skip(c).take(span).fold<double>(0, (s, v) => s + v);
        final info = _CellInfo(r, c, span, rowSpan, cell);
        cells.add(info);
        final ml = pres.emuToPx(cell.marginLeftEmu);
        final mr = pres.emuToPx(cell.marginRightEmu);
        final mt = pres.emuToPx(cell.marginTopEmu);
        final mb = pres.emuToPx(cell.marginBottomEmu);
        final innerW = math.max(w - ml - mr, 1.0);
        children.add(
          LayoutId(
            id: info.id,
            child: Padding(
              padding: EdgeInsets.fromLTRB(ml, mt, mr, mb),
              child: SizedBox(
                width: innerW,
                child: cell.paragraphs.isEmpty
                    ? const SizedBox.shrink()
                    : text.column(
                        cell.paragraphs,
                        TextBodyProperties.defaults,
                        innerW,
                      ),
              ),
            ),
          ),
        );
      }
    }

    final geometry = _TableGeometry(
      colWidths: colWidths,
      minRowHeights: rows.map((r) => pres.emuToPx(r.heightEmu)).toList(),
    );
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _TablePainter(geometry, cells, pres, background: true),
              ),
            ),
          ),
          Positioned.fill(
            child: CustomMultiChildLayout(
              delegate: _TableLayoutDelegate(geometry, cells),
              children: children,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter:
                    _TablePainter(geometry, cells, pres, background: false),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CellInfo {
  final int row;
  final int col;
  final int colSpan;
  final int rowSpan;
  final SlideTableCell cell;
  _CellInfo(this.row, this.col, this.colSpan, this.rowSpan, this.cell);
  String get id => '$row:$col';
}

class _TableGeometry {
  final List<double> colWidths;
  final List<double> minRowHeights;
  List<double> rowHeights = const [];
  _TableGeometry({required this.colWidths, required this.minRowHeights});

  double colX(int c) => colWidths.take(c).fold(0.0, (s, v) => s + v);
  double rowY(int r) => rowHeights.take(r).fold(0.0, (s, v) => s + v);

  Rect cellRect(_CellInfo info) {
    final x = colX(info.col);
    final y = rowY(info.row);
    final w = colWidths
        .skip(info.col)
        .take(info.colSpan)
        .fold<double>(0, (s, v) => s + v);
    final h = rowHeights
        .skip(info.row)
        .take(info.rowSpan)
        .fold<double>(0, (s, v) => s + v);
    return Rect.fromLTWH(x, y, w, h);
  }
}

class _TableLayoutDelegate extends MultiChildLayoutDelegate {
  final _TableGeometry g;
  final List<_CellInfo> cells;
  _TableLayoutDelegate(this.g, this.cells);

  @override
  void performLayout(Size size) {
    final heights = List<double>.of(g.minRowHeights);
    final natural = <String, Size>{};
    for (final c in cells) {
      if (!hasChild(c.id)) continue;
      final w = g.colWidths
          .skip(c.col)
          .take(c.colSpan)
          .fold<double>(0, (s, v) => s + v);
      natural[c.id] = layoutChild(
        c.id,
        BoxConstraints(minWidth: 0, maxWidth: w),
      );
    }
    // Linhas simples primeiro; depois garante altura das mescladas.
    for (final c in cells) {
      final s = natural[c.id];
      if (s == null || c.rowSpan != 1) continue;
      if (c.row < heights.length) {
        heights[c.row] = math.max(heights[c.row], s.height);
      }
    }
    for (final c in cells) {
      final s = natural[c.id];
      if (s == null || c.rowSpan == 1) continue;
      final end = math.min(c.row + c.rowSpan, heights.length);
      final sum = heights.sublist(c.row, end).fold<double>(0, (a, b) => a + b);
      if (s.height > sum) heights[end - 1] += s.height - sum;
    }
    g.rowHeights = heights;
    for (final c in cells) {
      final s = natural[c.id];
      if (s == null) continue;
      final rect = g.cellRect(c);
      final dy = switch (c.cell.anchor) {
        VerticalAlignment.top => 0.0,
        VerticalAlignment.middle => (rect.height - s.height) / 2,
        VerticalAlignment.bottom => rect.height - s.height,
      };
      positionChild(c.id, Offset(rect.left, rect.top + math.max(dy, 0)));
    }
  }

  @override
  bool shouldRelayout(_TableLayoutDelegate oldDelegate) => true;
}

class _TablePainter extends CustomPainter {
  final _TableGeometry g;
  final List<_CellInfo> cells;
  final PresentationData pres;
  final bool background;
  _TablePainter(this.g, this.cells, this.pres, {required this.background});

  @override
  void paint(Canvas canvas, Size size) {
    if (g.rowHeights.isEmpty) return;
    final pxPerPt = pres.ptToPx(1);
    final pxPerEmu = pres.emuToPx(1);
    for (final c in cells) {
      final rect = g.cellRect(c);
      final cell = c.cell;
      if (background) {
        DrawingPaint.fillPath(
          canvas,
          Path()..addRect(rect),
          rect,
          cell.fill,
          pxPerEmu: pxPerEmu,
        );
        continue;
      }
      void edge(ShapeLine? line, Offset a, Offset b) {
        if (line == null || line.color == null) return;
        DrawingPaint.strokePath(
          canvas,
          Path()
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy),
          ShapeLine(
            color: line.color,
            widthPt: line.widthPt,
            dash: line.dash,
            customDash: line.customDash,
            cap: 'sq',
            compound: line.compound,
          ),
          pxPerPt: pxPerPt,
          drawArrows: false,
        );
      }

      edge(cell.borderTop, rect.topLeft, rect.topRight);
      edge(cell.borderBottom, rect.bottomLeft, rect.bottomRight);
      edge(cell.borderLeft, rect.topLeft, rect.bottomLeft);
      edge(cell.borderRight, rect.topRight, rect.bottomRight);
      edge(cell.borderDiagDown, rect.topLeft, rect.bottomRight);
      edge(cell.borderDiagUp, rect.bottomLeft, rect.topRight);
    }
  }

  @override
  bool shouldRepaint(_TablePainter oldDelegate) => true;
}
