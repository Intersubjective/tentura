import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const privatePersonLimit = 200;

String privatePersonLimitMessage(String locale) => switch (locale) {
  'en' => 'Remove someone not on Tentura yet first.',
  'ru' => 'Сначала удалите с карты кого-нибудь, кого ещё нет в Тентуре.',
  _ => throw ArgumentError.value(locale),
};

Map<String, dynamic> privatePersonLimitError() => {
  'message': privatePersonLimitMessage('en'),
  'extensions': {'code': '1006', 'reason': 'phantom_cap_reached'},
};

void expectFullCapacityMessage(WidgetTester tester, Finder message) {
  expect(tester.takeException(), isNull);
  expect(message, findsOneWidget);
  expect(message.hitTestable(), findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(message);
  expect(paragraph.didExceedMaxLines, isFalse);

  final viewport = Offset.zero & tester.binding.renderViews.single.size;
  final lines = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: paragraph.text.toPlainText().length,
    ),
  );
  expect(lines, isNotEmpty);
  for (final line in lines) {
    final bounds = line.toRect().shift(paragraph.localToGlobal(Offset.zero));
    expect(viewport.contains(bounds.topLeft), isTrue);
    expect(viewport.contains(bounds.bottomRight), isTrue);
  }
}
