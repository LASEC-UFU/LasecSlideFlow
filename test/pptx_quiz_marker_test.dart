import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/utils/pptx_quiz_marker.dart';

void main() {
  test('recognizes the existing QUIZ alt-text marker and its options', () {
    final marker = PptxQuizMarker.parse('''
      Material do professor
      {QUIZ tempo=45; tipo="multichoice"}
      quiz_mostrar_resposta=sim
    ''');

    expect(marker, isNotNull);
    expect(marker!.intOption(['tempo']), 45);
    expect(marker.option(['tipo']), 'multichoice');
    expect(marker.boolOption(['mostrar_resposta']), isTrue);
  });

  test('does not treat ordinary PowerPoint alt text as a quiz', () {
    expect(PptxQuizMarker.parse('Imagem decorativa do laboratório'), isNull);
  });
}
