import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/services/slideflow_quiz_package_service.dart';

void main() {
  test('writes and reads a standalone quiz package referenced by PPTX', () {
    final service = SlideFlowQuizPackageService();
    final encoded = service.encode(const SlideFlowQuizPackage(
      title: 'Metrologia',
      moodleXmlByQuizId: {'metrologia-q01': '<quiz><question/></quiz>'},
    ));

    expect(utf8.decode(encoded.take(2).toList()), 'PK');
    final decoded = service.decode(encoded);
    expect(decoded.title, 'Metrologia');
    expect(decoded.moodleXmlByQuizId['metrologia-q01'],
        '<quiz><question/></quiz>');
  });
}
