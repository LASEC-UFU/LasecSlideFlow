import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'drag_drop_common.dart';

/// Moodle "drag and drop onto image" (ddimageortext) and "drag and drop
/// markers" (ddmarker), as in the Moodle app: tap an item to select it, then
/// tap a drop zone (or, for markers, a point of the image) to drop it. Tap a
/// placed item to select it again; tap the item box to take it back.
///
/// [dd] is the question's `display['dd']`: background image and its size,
/// drag items and the ddimageortext drop zones. Responses use Moodle's
/// format: drop zone input = drag item number; marker input = "x,y;x,y" in
/// image pixels.
class DdImageQuestion extends StatefulWidget {
  const DdImageQuestion({
    super.key,
    required this.dd,
    required this.selectedAnswers,
    required this.disabled,
    required this.onChanged,
    this.compact = false,
  });

  final Map<String, dynamic> dd;
  final Map<String, String> selectedAnswers;
  final bool disabled;
  final bool compact;
  final void Function(String name, String value) onChanged;

  @override
  State<DdImageQuestion> createState() => _DdImageQuestionState();
}

/// The selected item: drag item / marker [no], and where it is placed now
/// (a drop zone, or the index of a placed marker), if it is.
class _Selection {
  const _Selection(this.no, {this.fromZone, this.index});

  final int no;
  final String? fromZone;
  final int? index;

  bool same(_Selection? other) =>
      other != null &&
      other.no == no &&
      other.fromZone == fromZone &&
      other.index == index;
}

class _DdImageQuestionState extends State<DdImageQuestion> {
  Uint8List? _background;
  final _images = <int, Uint8List>{};
  String? _decoded;
  _Selection? _selected;

  bool get _isMarker => widget.dd['kind'] == 'marker';
  double get _width => (widget.dd['width'] as num?)?.toDouble() ?? 600;
  double get _height => (widget.dd['height'] as num?)?.toDouble() ?? 400;

  List<Map<String, dynamic>> _list(String key) => [
        for (final item in widget.dd[key] as List? ?? const [])
          Map<String, dynamic>.from(item as Map),
      ];

  static Uint8List? _bytes(Object? uri) {
    if (uri is! String) return null;
    try {
      return UriData.parse(uri).contentAsBytes();
    } on FormatException {
      return null;
    }
  }

  void _decode() {
    final key = '${widget.dd['background']}'.hashCode.toString();
    if (_decoded == key) return;
    _decoded = key;
    _background = _bytes(widget.dd['background']);
    _images.clear();
    for (final drag in _list('drags')) {
      final bytes = _bytes(drag['image']);
      if (bytes != null) _images[(drag['no'] as num).toInt()] = bytes;
    }
  }

  void _select(_Selection? selection) => setState(() => _selected =
      selection == null || selection.same(_selected) ? null : selection);

  @override
  Widget build(BuildContext context) {
    _decode();
    final background = _background;
    if (background == null) {
      return const Text('Imagem de fundo da questão não encontrada.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.disabled) ...[
          const TapToDropHint(),
          const SizedBox(height: 10),
        ],
        LayoutBuilder(builder: (context, constraints) {
          final scale = math.min(1.0, constraints.maxWidth / _width);
          return Center(
            child: SizedBox(
              width: _width * scale,
              height: _height * scale,
              // Everything is laid out in image pixels and scaled together.
              child: FittedBox(
                fit: BoxFit.fill,
                child: SizedBox(
                  width: _width,
                  height: _height,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: _isMarker
                            ? GestureDetector(
                                onTapUp: (details) =>
                                    _placeMarker(details.localPosition),
                                child: Image.memory(background,
                                    fit: BoxFit.fill, gaplessPlayback: true),
                              )
                            : Image.memory(background,
                                fit: BoxFit.fill, gaplessPlayback: true),
                      ),
                      if (_isMarker) ..._placedMarkers() else ..._dropZones(),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
        const SizedBox(height: 12),
        _pool(),
      ],
    );
  }

  // ---- ddimageortext ----

  Map<String, dynamic>? _drag(int no) =>
      _list('drags').where((d) => (d['no'] as num).toInt() == no).firstOrNull;

  int _group(Map<String, dynamic> item) =>
      (item['group'] as num?)?.toInt() ?? 1;

  /// Moodle makes every drop zone of a group as big as its largest item.
  Size _groupSize(int group) {
    var width = 40.0, height = 24.0;
    for (final drag in _list('drags').where((d) => _group(d) == group)) {
      final size = _itemSize(drag);
      width = math.max(width, size.width);
      height = math.max(height, size.height);
    }
    return Size(width, height);
  }

  Size _itemSize(Map<String, dynamic> drag) {
    final w = (drag['w'] as num?)?.toDouble();
    final h = (drag['h'] as num?)?.toDouble();
    if (drag['image'] != null && w != null && h != null) {
      return Size(w + 8, h + 8);
    }
    final painter = TextPainter(
      text: TextSpan(text: '${drag['text']}', style: _itemTextStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    return Size(painter.width + 20, painter.height + 12);
  }

  static const _itemTextStyle =
      TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black);

  Widget _item(Map<String, dynamic> drag, {bool selected = false, Size? size}) {
    final no = (drag['no'] as num).toInt();
    final color = dragGroupColor(_group(drag));
    final image = _images[no];
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: size?.width,
      height: size?.height,
      alignment: Alignment.center,
      padding: image == null
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
          : const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            color.withValues(alpha: selected ? 0.6 : 0.3), Colors.white),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color, width: selected ? 3 : 1.5),
        boxShadow: selected
            ? [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8)]
            : null,
      ),
      child: image != null
          ? Image.memory(image,
              width: (drag['w'] as num?)?.toDouble(),
              height: (drag['h'] as num?)?.toDouble())
          : Text('${drag['text']}', style: _itemTextStyle),
    );
  }

  List<Widget> _dropZones() {
    return [
      for (final zone in _list('drops'))
        Positioned(
          left: (zone['x'] as num).toDouble(),
          top: (zone['y'] as num).toDouble(),
          child: _dropZone(zone),
        ),
    ];
  }

  Widget _dropZone(Map<String, dynamic> zone) {
    final name = '${zone['name']}';
    final group = _group(zone);
    final size = _groupSize(group);
    final color = dragGroupColor(group);
    final placedNo = int.tryParse(widget.selectedAnswers[name] ?? '');
    final placed = placedNo == null ? null : _drag(placedNo);
    final selected = _selected;
    final selectedDrag = selected == null ? null : _drag(selected.no);
    final accepts = !widget.disabled &&
        selectedDrag != null &&
        selected!.fromZone != name &&
        _group(selectedDrag) == group;

    void place(int no, String? from) {
      if (from != null && from != name) widget.onChanged(from, '');
      widget.onChanged(name, '$no');
    }

    return DragTarget<_Selection>(
      key: ValueKey('dd-drop-$name'),
      onWillAcceptWithDetails: (details) =>
          !widget.disabled &&
          _group(_drag(details.data.no) ?? const {}) == group,
      onAcceptWithDetails: (details) {
        place(details.data.no, details.data.fromZone);
        setState(() => _selected = null);
      },
      builder: (context, candidates, rejected) {
        final highlight = accepts || candidates.isNotEmpty;
        final Widget content = placed != null
            ? _draggable(placed, _Selection(placedNo!, fromZone: name), size)
            : Container(
                width: size.width,
                height: size.height,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: highlight ? 0.45 : 0.18),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: color, width: highlight ? 3 : 1.5),
                ),
              );
        if (!accepts) return content;
        return GestureDetector(
          onTap: () {
            place(selected.no, selected.fromZone);
            setState(() => _selected = null);
          },
          child: AbsorbPointer(child: content),
        );
      },
    );
  }

  Widget _draggable(Map<String, dynamic> drag, _Selection selection,
      [Size? size]) {
    final item = _item(drag, selected: selection.same(_selected), size: size);
    if (widget.disabled) return item;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => _select(selection),
        child: Draggable<_Selection>(
          data: selection,
          onDragStarted: () => setState(() => _selected = null),
          feedback: Material(
              color: Colors.transparent, child: _item(drag, size: size)),
          childWhenDragging: Opacity(opacity: 0.35, child: item),
          child: item,
        ),
      ),
    );
  }

  // ---- ddmarker ----

  List<Offset> _points(String name) => [
        for (final pair in (widget.selectedAnswers[name] ?? '').split(';'))
          if (pair.split(',') case [final x, final y])
            if ((double.tryParse(x), double.tryParse(y))
                case (final px?, final py?))
              Offset(px, py),
      ];

  String _encode(List<Offset> points) => [
        for (final p in points) '${p.dx.round()},${p.dy.round()}',
      ].join(';');

  Map<String, dynamic>? _marker(int no) =>
      _list('markers').where((m) => (m['no'] as num).toInt() == no).firstOrNull;

  int _remaining(Map<String, dynamic> marker) {
    if (marker['infinite'] == true) return 1 << 20;
    final count = (marker['count'] as num?)?.toInt() ?? 1;
    return count - _points('${marker['name']}').length;
  }

  void _placeMarker(Offset position) {
    final selected = _selected;
    if (widget.disabled || selected == null) return;
    final marker = _marker(selected.no);
    if (marker == null) return;
    final name = '${marker['name']}';
    final point = Offset(position.dx.clamp(0, _width).toDouble(),
        position.dy.clamp(0, _height).toDouble());
    final points = _points(name);
    if (selected.index != null && selected.index! < points.length) {
      points[selected.index!] = point;
    } else if (_remaining(marker) > 0) {
      points.add(point);
    } else {
      return;
    }
    widget.onChanged(name, _encode(points));
    setState(() => _selected = null);
  }

  List<Widget> _placedMarkers() {
    final widgets = <Widget>[];
    for (final marker in _list('markers')) {
      final no = (marker['no'] as num).toInt();
      final points = _points('${marker['name']}');
      for (var i = 0; i < points.length; i++) {
        final selection = _Selection(no, index: i);
        final selected = selection.same(_selected);
        widgets.add(Positioned(
          left: points[i].dx - 12,
          top: points[i].dy - 12,
          child: GestureDetector(
            onTap: widget.disabled ? null : () => _select(selection),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_circle_outline_rounded,
                    size: 24,
                    color: selected ? AppTheme.warning : Colors.redAccent),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: selected ? AppTheme.warning : Colors.white,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: Colors.black54),
                  ),
                  child: Text('${marker['text']}', style: _itemTextStyle),
                ),
              ],
            ),
          ),
        ));
      }
    }
    return widgets;
  }

  // ---- item box ----

  Widget _pool() {
    final selected = _selected;
    final placedSelected = selected != null &&
        (selected.fromZone != null || selected.index != null);
    final children = <Widget>[];
    if (_isMarker) {
      for (final marker in _list('markers')) {
        final no = (marker['no'] as num).toInt();
        if (_remaining(marker) <= 0) continue;
        final selection = _Selection(no);
        final isSelected = selection.same(selected);
        children.add(GestureDetector(
          onTap: widget.disabled ? null : () => _select(selection),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isSelected ? AppTheme.warning : Colors.white,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                  color: isSelected ? AppTheme.warning : Colors.black54,
                  width: isSelected ? 3 : 1),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.add_circle_outline_rounded,
                  size: 18, color: Colors.redAccent),
              const SizedBox(width: 4),
              Text('${marker['text']}', style: _itemTextStyle),
            ]),
          ),
        ));
      }
    } else {
      final placed = {
        for (final zone in _list('drops'))
          int.tryParse(widget.selectedAnswers['${zone['name']}'] ?? ''),
      };
      for (final drag in _list('drags')) {
        final no = (drag['no'] as num).toInt();
        if (drag['infinite'] != true && placed.contains(no)) continue;
        children.add(_draggable(drag, _Selection(no)));
      }
    }

    void takeBack() {
      final s = _selected!;
      if (s.fromZone != null) {
        widget.onChanged(s.fromZone!, '');
      } else if (s.index != null) {
        final marker = _marker(s.no);
        if (marker != null) {
          final name = '${marker['name']}';
          final points = _points(name)..removeAt(s.index!);
          widget.onChanged(name, _encode(points));
        }
      }
      setState(() => _selected = null);
    }

    return DragTarget<_Selection>(
      onWillAcceptWithDetails: (details) =>
          !widget.disabled && details.data.fromZone != null,
      onAcceptWithDetails: (details) =>
          widget.onChanged(details.data.fromZone!, ''),
      builder: (context, candidates, rejected) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: !widget.disabled && placedSelected ? takeBack : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(
                alpha: placedSelected || candidates.isNotEmpty ? 0.35 : 0.2),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: placedSelected ? AppTheme.primary : Colors.white24),
          ),
          child: Wrap(spacing: 8, runSpacing: 8, children: children),
        ),
      ),
    );
  }
}
