import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lasec_slide_flow/core/config/app_edition.dart';
import 'package:lasec_slide_flow/presentation/pages/professor/pptx_player_page.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Android tablets run the full editor as the presenter host', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(AppEdition.isPlayer, isFalse);
    expect(AppEdition.isLocalHost, isTrue);
  });

  test('Windows keeps the full editor unless the player is requested', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(AppEdition.isPlayer, isFalse);
    expect(AppEdition.isLocalHost, isTrue);
  });

  testWidgets('player starts with only an open action, no editing',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PptxPlayerPage()));
    expect(find.text('Abrir apresentação'), findsOneWidget);
    expect(find.text('Apresentar do início'), findsNothing);
    expect(find.textContaining('Editar'), findsNothing);
    expect(find.text('Nova apresentação'), findsNothing);
  });
}
