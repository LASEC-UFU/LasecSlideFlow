import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/application/presentation_command_bus.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/domain/presentation_document.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/ui/presentation_editor.dart';

void main() {
  testWidgets('Insert ribbon creates an editable table', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = PresentationData(
      slides: const [SlideData(index: 0, elements: [])],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    await tester.pumpWidget(MaterialApp(home: PresentationEditor(bus: bus)));
    await tester.tap(find.text('Inserir').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tabela').first);
    await tester.pumpAndSettle();
    final fields = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), '2');
    await tester.enterText(fields.at(1), '4');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Inserir')));
    await tester.pumpAndSettle();
    final table = bus.currentSlide!.layers.single.content as TableElement;
    expect(table.rows, hasLength(2));
    expect(table.rows.first.cells, hasLength(4));
    bus.selectElements([bus.currentSlide!.layers.single.id]);
    await tester.pumpAndSettle();
    final insertRow = find.text('Inserir linha abaixo').first;
    await tester.ensureVisible(insertRow);
    await tester.tap(insertRow);
    await tester.pumpAndSettle();
    expect((bus.currentSlide!.layers.single.content as TableElement).rows,
        hasLength(3));
    final deleteRow = find.text('Excluir linha').first;
    await tester.ensureVisible(deleteRow);
    await tester.tap(deleteRow);
    await tester.pumpAndSettle();
    expect((bus.currentSlide!.layers.single.content as TableElement).rows,
        hasLength(2));
    final insertColumn = find.text('Inserir coluna à direita').first;
    await tester.ensureVisible(insertColumn);
    await tester.tap(insertColumn);
    await tester.pumpAndSettle();
    expect(
        (bus.currentSlide!.layers.single.content as TableElement).colWidthsEmu,
        hasLength(5));
    final deleteColumn = find.text('Excluir coluna').first;
    await tester.ensureVisible(deleteColumn);
    await tester.tap(deleteColumn);
    await tester.pumpAndSettle();
    expect(
        (bus.currentSlide!.layers.single.content as TableElement).colWidthsEmu,
        hasLength(4));
    final merge = find.text('Mesclar células').first;
    await tester.ensureVisible(merge);
    await tester.tap(merge);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Mesclar')));
    await tester.pumpAndSettle();
    final merged = bus.currentSlide!.layers.single.content as TableElement;
    expect(merged.rows.first.cells.first.gridSpan, 2);
    expect(merged.rows.first.cells[1].hMerge, true);
    final unmerge = find.text('Separar células').first;
    await tester.ensureVisible(unmerge);
    await tester.tap(unmerge);
    await tester.pumpAndSettle();
    final separated = bus.currentSlide!.layers.single.content as TableElement;
    expect(separated.rows.first.cells.first.gridSpan, 1);
    expect(separated.rows.first.cells[1].hMerge, false);
  });

  testWidgets('table cell panel edits a native text run', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const table = TableElement(
      xEmu: 100,
      yEmu: 100,
      cxEmu: 400,
      cyEmu: 160,
      zOrder: 0,
      shapeId: 7,
      rows: [
        SlideTableRow(heightEmu: 160, cells: [
          SlideTableCell(paragraphs: [
            TextParagraph(
              runs: [
                TextRun(text: 'Original', props: RunProperties(bold: true))
              ],
              props: ParagraphProperties(),
            )
          ]),
        ])
      ],
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [table])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    await tester.pumpWidget(MaterialApp(home: PresentationEditor(bus: bus)));
    bus.selectElements([bus.currentSlide!.layers.single.id]);
    await tester.pumpAndSettle();
    final field = find.byKey(
        ValueKey('${bus.currentSlide!.layers.single.id}-cell-0-0-p0-r0'));
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.descendant(of: field, matching: find.byType(TextField)),
        'Atualizado');
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextButton>(
                find.descendant(of: field, matching: find.byType(TextButton)))
            .onPressed,
        isNotNull);
    await tester
        .tap(find.descendant(of: field, matching: find.text('Aplicar texto')));
    await tester.pumpAndSettle();
    expect(bus.history.length, 1);
    final cell = (bus.currentSlide!.layers.single.content as TableElement)
        .rows
        .single
        .cells
        .single;
    expect(cell.paragraphs.single.runs.single.text, 'Atualizado');
    expect(cell.paragraphs.single.runs.single.props.bold, true);
    final fillField = find.byKey(
        ValueKey('${bus.currentSlide!.layers.single.id}-cell-0-0-fill-null'));
    await tester.ensureVisible(fillField);
    await tester.pumpAndSettle();
    await tester.enterText(fillField, '#123456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final filledCell = (bus.currentSlide!.layers.single.content as TableElement)
        .rows
        .single
        .cells
        .single;
    expect((filledCell.fill as SolidFill).color.toARGB32(), 0xff123456);
    final style = find.byKey(
        ValueKey('${bus.currentSlide!.layers.single.id}-cell-0-0-p0-r0-style'));
    await tester.ensureVisible(style);
    await tester.tap(style);
    await tester.pumpAndSettle();
    final bold = find.descendant(of: style, matching: find.text('Negrito'));
    await tester.ensureVisible(bold);
    await tester.tap(bold);
    await tester.pumpAndSettle();
    final styledCell = (bus.currentSlide!.layers.single.content as TableElement)
        .rows
        .single
        .cells
        .single;
    expect(styledCell.paragraphs.single.runs.single.props.bold, false);
    expect(styledCell.paragraphs.single.runs.single.text, 'Atualizado');
  });
  testWidgets('paragraph panel edits only the chosen paragraph',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const shape = ShapeElement(
      xEmu: 100,
      yEmu: 100,
      cxEmu: 300,
      cyEmu: 200,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [
        TextParagraph(
          runs: [TextRun(text: 'Primeiro', props: RunProperties())],
          props: ParagraphProperties(),
        ),
        TextParagraph(
          runs: [TextRun(text: 'Segundo', props: RunProperties())],
          props: ParagraphProperties(),
        ),
      ],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    await tester.pumpWidget(MaterialApp(home: PresentationEditor(bus: bus)));
    bus.selectElements([bus.currentSlide!.layers.single.id]);
    await tester.pumpAndSettle();
    final first = find.text('Parágrafo 1');
    for (var i = 0; i < 8 && tester.getRect(first).center.dy > 850; i++) {
      await tester.dragFrom(const Offset(1588, 750), const Offset(0, -450));
      await tester.pumpAndSettle();
    }
    await tester.tap(first);
    await tester.pumpAndSettle();
    final bullet = find
        .byKey(ValueKey('${bus.currentSlide!.layers.single.id}-bullet-0-none'));
    for (var i = 0; i < 8 && tester.getRect(bullet).center.dy > 850; i++) {
      await tester.dragFrom(const Offset(1588, 750), const Offset(0, -450));
      await tester.pumpAndSettle();
    }
    await tester.tap(bullet);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marcador').last);
    await tester.pumpAndSettle();
    final paragraphs =
        (bus.currentSlide!.layers.single.content as ShapeElement).paragraphs;
    expect(paragraphs.first.props.bullet?.char, '•');
    expect(paragraphs.last.props.bullet, isNull);
  });

  testWidgets('Ctrl+C and Ctrl+V paste into another slide', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const shape = ShapeElement(
      xEmu: 100,
      yEmu: 100,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 7,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [shape]),
        SlideData(index: 1, elements: []),
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus =
        PresentationCommandBus(PresentationDocument.fromPresentation(source));
    addTearDown(bus.dispose);
    await tester.pumpWidget(MaterialApp(home: PresentationEditor(bus: bus)));
    await tester.pumpAndSettle();
    bus.selectElements([bus.currentSlide!.layers.single.id]);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    bus.selectSlide(bus.document.slides.last.id);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(bus.currentSlide!.layers.length, 1);
    expect(bus.currentSlide!.layers.single.nativeSourceSlideIndex, 0);
  });

  testWidgets('canvas marquee and Shift click select multiple native objects',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const first = ShapeElement(
      xEmu: 100,
      yEmu: 100,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 0,
      shapeId: 1,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    const second = ShapeElement(
      xEmu: 300,
      yEmu: 100,
      cxEmu: 100,
      cyEmu: 100,
      zOrder: 1,
      shapeId: 2,
      paragraphs: [],
      bodyProps: TextBodyProperties(),
    );
    final source = PresentationData(
      slides: const [
        SlideData(index: 0, elements: [first, second])
      ],
      slideWidthEmu: 1280,
      slideHeightEmu: 720,
      theme: OOXMLTheme.defaultTheme,
    );
    final bus = PresentationCommandBus(
      PresentationDocument.fromPresentation(source),
    );
    addTearDown(bus.dispose);
    await tester.pumpWidget(
      MaterialApp(home: PresentationEditor(bus: bus)),
    );
    await tester.pumpAndSettle();
    final canvas = find.byWidgetPredicate((widget) =>
        widget is SizedBox &&
        widget.key is GlobalKey &&
        widget.width == 1280 &&
        widget.height == 720);
    final rect = tester.getRect(canvas);
    Offset point(double x, double y) => Offset(
          rect.left + x * rect.width / 1280,
          rect.top + y * rect.height / 720,
        );
    await tester.dragFrom(point(50, 50), point(450, 250) - point(50, 50));
    await tester.pumpAndSettle();
    expect(bus.selection.length, 2);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(point(150, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(bus.selection.length, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(point(150, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(bus.selection.length, 2);
    final oldX = bus.currentSlide!.layers.map((layer) => layer.x).toList();
    final gesture = await tester.startGesture(point(150, 150));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(bus.selection.length, 2);
    final movedX = bus.currentSlide!.layers.map((layer) => layer.x).toList();
    for (var i = 0; i < movedX.length; i++) {
      expect(movedX[i], closeTo(oldX[i] + 130 * 1280 / rect.width, 0.1));
    }
    bus.undo();
    expect(bus.currentSlide!.layers.map((layer) => layer.x).toList(), oldX);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agrupar'));
    await tester.pumpAndSettle();
    final groupIds = bus.currentSlide!.layers
        .map((layer) => layer.content.groupIds.single)
        .toSet();
    expect(groupIds, hasLength(1));
    bus.selectElements(const []);
    await tester.pumpAndSettle();
    await tester.tapAt(point(150, 150));
    await tester.pumpAndSettle();
    expect(bus.selection.length, 2);
    expect(find.text('Grupo com 2 objetos'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.tapAt(point(150, 150));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(bus.selection.length, 1);
    final groupOldX = bus.currentSlide!.layers.map((layer) => layer.x).toList();
    final groupGesture = await tester.startGesture(point(150, 150));
    await groupGesture.moveBy(const Offset(25, 0));
    await tester.pump();
    await groupGesture.moveBy(const Offset(25, 0));
    await tester.pump();
    await groupGesture.moveBy(const Offset(25, 0));
    await tester.pump();
    await groupGesture.up();
    await tester.pumpAndSettle();
    expect(bus.selection.length, 2);
    final groupMovedX =
        bus.currentSlide!.layers.map((layer) => layer.x).toList();
    expect(groupMovedX[0], greaterThan(groupOldX[0]));
    expect(groupMovedX[1] - groupOldX[1],
        closeTo(groupMovedX[0] - groupOldX[0], 0.1));
    bus.undo();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desagrupar'));
    await tester.pumpAndSettle();
    expect(
        bus.currentSlide!.layers
            .every((layer) => layer.content.groupIds.isEmpty),
        true);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Alinhar objetos selecionados'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alinhar à esquerda'));
    await tester.pumpAndSettle();
    final alignedX = bus.currentSlide!.layers.map((layer) => layer.x).toList();
    expect(alignedX[0], alignedX[1]);
    bus.undo();
    expect(bus.currentSlide!.layers.map((layer) => layer.x).toList(), oldX);
  });
}
