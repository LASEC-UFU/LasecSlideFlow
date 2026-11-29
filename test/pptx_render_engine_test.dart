import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart' show RelativeRect, TextAlign;
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/pptx_editor/models/pptx_models.dart';
import 'package:lasec_slide_flow/pptx_editor/parsers/ooxml_helpers.dart';
import 'package:lasec_slide_flow/pptx_editor/presentation/infrastructure/native_codec.dart';
import 'package:lasec_slide_flow/pptx_editor/render/number_format.dart';
import 'package:lasec_slide_flow/pptx_editor/render/ooxml_geometry.dart';
import 'package:lasec_slide_flow/pptx_editor/render/text_layout.dart';
import 'package:xml/xml.dart';

void main() {
  group('geometria DrawingML', () {
    test('todas as formas predefinidas da especificação geram caminho', () {
      const names = [
        'rect',
        'ellipse',
        'roundRect',
        'triangle',
        'rightArrow',
        'star5',
        'heart',
        'cloud',
        'can',
        'cube',
        'donut',
        'blockArc',
        'wedgeRectCallout',
        'flowChartDecision',
        'bentConnector3',
        'curvedConnector3',
        'gear9',
        'leftRightRibbon',
        'mathPlus',
        'chartX',
      ];
      for (final n in names) {
        final g = OoxmlGeometry.preset(n, const Size(914400, 457200), 1 / 9525);
        expect(g, isNotNull, reason: n);
        expect(g!.paths, isNotEmpty, reason: n);
      }
    });

    test('retângulo cobre a caixa e a elipse tem retângulo de texto interno',
        () {
      final rect = OoxmlGeometry.preset('rect', const Size(100, 50), 1)!;
      expect(rect.outline.getBounds(), const Rect.fromLTWH(0, 0, 100, 50));
      final ellipse = OoxmlGeometry.preset('ellipse', const Size(100, 50), 1)!;
      final tr = ellipse.textRect!;
      expect(tr.left, greaterThan(10));
      expect(tr.right, lessThan(90));
    });

    test('ajustes (avLst) alteram a forma', () {
      final a = OoxmlGeometry.preset(
        'roundRect',
        const Size(100, 100),
        1,
        adjust: const {'adj': 0},
      )!;
      final b = OoxmlGeometry.preset(
        'roundRect',
        const Size(100, 100),
        1,
        adjust: const {'adj': 50000},
      )!;
      expect(a.outline.contains(const Offset(1, 1)), isTrue);
      expect(b.outline.contains(const Offset(1, 1)), isFalse);
    });

    test('geometria personalizada (custGeom)', () {
      const xml =
          '<a:custGeom xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
          '<a:pathLst><a:path w="10" h="10"><a:moveTo><a:pt x="0" y="0"/></a:moveTo>'
          '<a:lnTo><a:pt x="10" y="0"/></a:lnTo><a:lnTo><a:pt x="0" y="10"/></a:lnTo>'
          '<a:close/></a:path></a:pathLst></a:custGeom>';
      final g = OoxmlGeometry.custom(xml, const Size(100, 100), 1)!;
      expect(g.outline.contains(const Offset(10, 10)), isTrue);
      expect(g.outline.contains(const Offset(90, 90)), isFalse);
    });
  });

  group('cores', () {
    final cr = ColorResolver(OOXMLTheme.defaultTheme);
    Color resolve(String inner) => cr.resolveColorElement(
          XmlDocument.parse(
            '<a:solidFill xmlns:a="a">$inner</a:solidFill>',
          ).rootElement,
        )!;

    test('tint e shade seguem o PowerPoint', () {
      final tint =
          resolve('<a:srgbClr val="000000"><a:tint val="40000"/></a:srgbClr>');
      expect(tint.r, greaterThan(0.75)); // 40% da cor + 60% branco
      final shade =
          resolve('<a:srgbClr val="FFFFFF"><a:shade val="50000"/></a:srgbClr>');
      expect(shade.r, closeTo(0.735, 0.01)); // metade em luz linear
    });

    test('mapa de cores do master (bg1/tx1)', () {
      final dark = cr.withClrMap(const {'bg1': 'dk1', 'tx1': 'lt1'});
      final c = dark.resolveColorElement(
        XmlDocument.parse(
          '<a:solidFill xmlns:a="a"><a:schemeClr val="tx1"/></a:solidFill>',
        ).rootElement,
      )!;
      expect(c, const Color(0xFFFFFFFF));
    });

    test('lumMod/lumOff e alpha', () {
      final c = resolve(
        '<a:srgbClr val="000000"><a:lumMod val="65000"/><a:lumOff val="35000"/>'
        '<a:alpha val="50000"/></a:srgbClr>',
      );
      expect(c.r, closeTo(0.35, 0.01));
      expect(c.a, closeTo(0.5, 0.01));
    });
  });

  group('formatos numéricos', () {
    test('decimais, porcentagem, milhar e data', () {
      expect(formatExcelNumber(4.95, '0.00'), '4,95');
      expect(formatExcelNumber(0.25, '0%'), '25%');
      expect(formatExcelNumber(1234567, '#,##0'), '1.234.567');
      expect(formatExcelNumber(37261, 'm/d/yyyy'), '05/01/2002');
      expect(formatExcelNumber(2.5, 'General'), '2,5');
    });

    test('numeração automática', () {
      expect(PptxTextLayout.formatAutoNumber(3, 'arabicPeriod'), '3.');
      expect(PptxTextLayout.formatAutoNumber(2, 'alphaLcParenR'), 'b)');
      expect(PptxTextLayout.formatAutoNumber(4, 'romanUcPeriod'), 'IV.');
      expect(PptxTextLayout.formatAutoNumber(28, 'alphaUcPeriod'), 'AB.');
    });
  });

  test('codec nativo preserva os atributos novos', () {
    final shape = ShapeElement(
      xEmu: 1,
      yEmu: 2,
      cxEmu: 3,
      cyEmu: 4,
      zOrder: 5,
      rotationDeg: 30,
      flipH: true,
      shapeId: 7,
      presetGeometry: 'wedgeRectCallout',
      adjustValues: const {'adj1': -20833, 'adj2': 62500},
      fill: GradientFill(
        stops: const [
          GradientStop(color: Color(0xFFFF0000), position: 0),
          GradientStop(color: Color(0xFF0000FF), position: 1),
        ],
        angleDeg: 45,
        kind: 'circle',
        fillToRect: const RelativeRect.fromLTRB(0.5, 0.5, 0.5, 0.5),
      ),
      outline: const ShapeLine(
        color: Color(0xFF00FF00),
        widthPt: 2,
        dash: 'dashDot',
        headEnd: LineEnd(type: 'triangle', width: 'lg'),
        compound: 'dbl',
      ),
      effects: const ShapeEffects(
        outerShadow: ShadowEffect(color: Color(0x80000000), distEmu: 38100),
        softEdgeEmu: 12700,
      ),
      paragraphs: const [
        TextParagraph(
          runs: [
            TextRun(
              text: 'x',
              props: RunProperties(
                highlight: Color(0xFFFFFF00),
                hyperlink: true,
              ),
            ),
          ],
          props: ParagraphProperties(
            alignment: TextAlign.justify,
            indentEmu: -228600,
            bullet: BulletSpec(isAutoNum: true, autoNumScheme: 'romanUcPeriod'),
          ),
        ),
      ],
      bodyProps: const TextBodyProperties(vert: 'vert270', columns: 2),
    );
    final encoded = jsonEncode(encodeNative(shape));
    final back = decodeNative(jsonDecode(encoded)) as ShapeElement;
    expect(jsonEncode(encodeNative(back)), encoded);
    expect(back.flipH, isTrue);
    expect((back.fill as GradientFill).kind, 'circle');
    expect(back.outline!.headEnd!.type, 'triangle');
    expect(back.bodyProps.vert, 'vert270');
    expect(back.paragraphs.first.props.bullet!.autoNumScheme, 'romanUcPeriod');
  });
}
