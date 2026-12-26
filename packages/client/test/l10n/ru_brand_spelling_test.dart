import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// URLs and domain names: these are Latin by necessity (`tentura.io`,
/// `https://…tentura…`), so they are cut out before the brand check.
final _latinRequired = RegExp(
  r'(https?://\S+|[\w.-]*tentura\.(io|app|org|com)\S*)',
  caseSensitive: false,
);

/// Prepositions that never take the nominative: «в/к/о/для… Тентура» is
/// always a missing case ending («в Тентуре», «к Тентуре», «для Тентуры»).
final _undeclined = RegExp(
  r'(^|[\s«(])(в|во|к|ко|о|об|при|для|из|от|без|до|у)\s+Тентура(?![а-яё])',
  caseSensitive: false,
);

/// iPhone Settings lists the Home Screen app under the title in
/// `web/index.html`, so the one step that sends people to that entry must
/// spell it the same way.
const _iphoneSettingsStep = 'notificationStepsBlockedIphoneApp';

String _iphoneSettingsEntry() {
  final title = RegExp(
    '<meta name="apple-mobile-web-app-title" content="([^"]+)">',
  ).firstMatch(File('web/index.html').readAsStringSync())?.group(1);
  return '«Уведомления» › $title.';
}

Map<String, String> _ruValues() {
  final raw =
      jsonDecode(File('l10n/app_ru.arb').readAsStringSync())
          as Map<String, dynamic>;
  return {
    for (final e in raw.entries)
      if (!e.key.startsWith('@') && e.value is String) e.key: e.value as String,
  };
}

void main() {
  test('the People heading uses the declined Russian brand', () {
    expect(_ruValues()['peopleWithoutAccounts'], 'Ещё не в Тентуре');
  });

  test('Russian UI uses Cyrillic for the brand outside URLs', () {
    final values = _ruValues();
    final iphoneStep = values[_iphoneSettingsStep] ?? '';
    final iphoneEntry = _iphoneSettingsEntry();
    expect(iphoneStep, contains(iphoneEntry));
    values[_iphoneSettingsStep] = iphoneStep.replaceFirst(iphoneEntry, '');

    final offenders = <String>[
      for (final MapEntry(:key, :value) in values.entries)
        if (value
            .replaceAll(_latinRequired, '')
            .toLowerCase()
            .contains(
              'tentura',
            ))
          '$key: $value',
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('RU brand after a preposition is declined («в Тентуре»)', () {
    final offenders = <String>[
      for (final MapEntry(:key, :value) in _ruValues().entries)
        if (_undeclined.hasMatch(value)) '$key: $value',
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('the guard itself spots Latin and undeclined forms', () {
    String strip(String v) => v.replaceAll(_latinRequired, '');
    expect(strip('В Tentura с 4 ноября').contains('Tentura'), isTrue);
    expect(
      strip('Откройте https://dev.tentura.io').contains('tentura'),
      isFalse,
    );
    expect(_undeclined.hasMatch('Добро пожаловать в Тентура'), isTrue);
    expect(_undeclined.hasMatch('С 4 ноября в Тентуре'), isFalse);
    expect(_undeclined.hasMatch('Тентура — это место'), isFalse);
  });
}
