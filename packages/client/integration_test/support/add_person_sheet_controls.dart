import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Finder addPersonAction(String locale) => find.ancestor(
  of: find.text(lookupL10n(Locale(locale)).personCreateAddToMap),
  matching: find.byType(FilledButton),
);

Finder personAddedHeading(String locale, String name) => find.textContaining(
  locale == 'ru'
      ? '$name теперь на вашей карте'
      : RegExp('${RegExp.escape(name)}.*now on your map', caseSensitive: false),
  findRichText: true,
);

Finder skipPersonInvite(String locale) =>
    _action(locale, 'Не сейчас', r'^(Not now|Maybe later|Skip for now|Later)$');

Finder copyPersonInvite(String locale) =>
    _action(locale, 'Скопировать ссылку', '^Copy.*link');

Finder sharePersonInvite(String locale) => _action(
  locale,
  'Отправить приглашение…',
  r'^(?:Send|Share).*invit|^Invite(?:…|\.\.\.)',
);

Finder sharePersonInviteAgain(String locale) =>
    _action(locale, 'Отправить ещё раз…', '^(?:Send|Share).*again');

Finder finishPersonInvite(String locale) =>
    _action(locale, 'Готово', r'^Done$');

Finder _action(String locale, String russian, String english) => locale == 'ru'
    ? find.text(russian)
    : find.textContaining(RegExp(english, caseSensitive: false));
