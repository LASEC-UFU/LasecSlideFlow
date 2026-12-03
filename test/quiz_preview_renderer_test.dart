import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:lasec_slide_flow/core/utils/pptx_quiz_definition.dart';
import 'package:lasec_slide_flow/core/utils/quiz_preview_renderer.dart';

void main() {
  test('renders a stable 16:9 PNG without encoding the correct answer', () {
    const first = PptxQuizDefinition(
      question: 'Qual e a capital do Brasil?',
      choices: ['Brasilia', 'Recife', 'Manaus', 'Curitiba'],
      correctIndex: 0,
      moodleBaseUrl: 'https://moodle.example/private',
      extra: {'note': 'private-a'},
    );
    const changedPrivateFields = PptxQuizDefinition(
      question: 'Qual e a capital do Brasil?',
      choices: ['Brasilia', 'Recife', 'Manaus', 'Curitiba'],
      correctIndex: 3,
      moodleBaseUrl: 'https://moodle.example/other',
      extra: {'note': 'private-b'},
    );

    final png = QuizPreviewRenderer.render(first);
    final decoded = image.decodePng(png);
    expect(decoded, isNotNull);
    expect(decoded!.width, QuizPreviewRenderer.width);
    expect(decoded.height, QuizPreviewRenderer.height);
    expect(png, QuizPreviewRenderer.render(changedPrivateFields));
  });

  test('changes when the visible question content changes', () {
    final first = QuizPreviewRenderer.render(const PptxQuizDefinition(
      question: 'Questao 1',
      choices: ['A', 'B', 'C', 'D'],
    ));
    final changed = QuizPreviewRenderer.render(const PptxQuizDefinition(
      question: 'Questao 2',
      choices: ['A', 'B', 'C', 'D'],
    ));
    expect(changed, isNot(first));
  });

  test('renders the fifth and sixth alternatives', () {
    const base = PptxQuizDefinition(
      question: 'Escolha uma opção',
      choices: ['A', 'B', 'C', 'D', 'E', 'F'],
    );
    final original = QuizPreviewRenderer.render(base);
    final changed = QuizPreviewRenderer.render(
      base.copyWith(choices: ['A', 'B', 'C', 'D', 'E', 'Outra resposta']),
    );
    expect(changed, isNot(original));
  });
}
