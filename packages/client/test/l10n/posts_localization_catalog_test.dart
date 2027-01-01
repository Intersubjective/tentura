@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../features/inbox/posts_russian_copy.dart';
import '../support/client_l10n_generation.dart';

const _russianCatalogCopy = {
  'postsTabNewPost': 'Новый пост',
  'postsTabArchive': 'Архив',
  'postsSummaryArchived': 'Только для чтения по истечении срока',
  'postCardOpen': ruOpen,
  'postCardAddressedToYou': 'вам',
  'postCardForwardedVia': 'переслано: {name}',
  'postConversationYours': 'Ваш пост',
  'postDraftEyebrow': ruDraftEyebrow,
  'postDraftEdited': 'Изменён {age}',
  'postDraftUntitled': ruDraftUntitled,
  'postDraftContinue': ruDraftContinue,
  'postArchivedTag': ruArchivedTag,
  'postCardEndedOn': 'Завершён {date}',
  'postCardView': ruView,
  'postsEmptyActiveTitle': ruActiveEmptyTitle,
  'postsEmptyActiveBody':
      'Поделитесь чем-нибудь с людьми, которым доверяете. Посты доступны до 3 дней.',
  'postsEmptyMineTitle': 'У вас пока нет постов',
  'postsEmptyDraftsTitle': 'Нет черновиков',
  'postsEmptyDraftsBody': 'Здесь появятся посты, сохранённые без публикации.',
  'postsEmptyArchivedTitle': 'Нет архивных постов',
  'postsEmptyArchivedBody': 'Здесь появятся посты, срок которых истёк.',
};

const _pluralKeys = [
  'postsSummaryActive',
  'postsSummaryDrafts',
  'postsSummaryMine',
  'postCardReplies',
  'postCardNewReplies',
  'postRemainingSpokenDays',
  'postRemainingSpokenHours',
  'postRemainingSpokenMinutes',
];

void main() {
  test(
    'both Posts catalogs define the feed copy and generate the Russian labels',
    () async {
      final current = readGeneratedLocalizations('.');
      final fresh = await regenerateLocalizations();
      expect(
        fresh.keys,
        containsAll(['l10n.dart', 'l10n_en.dart', 'l10n_ru.dart']),
      );
      expect(
        [
          for (final name in {...current.keys, ...fresh.keys})
            if (current[name] != fresh[name]) name,
        ],
        isEmpty,
        reason: 'checked-out generated output differs from flutter gen-l10n',
      );
      final missing = <String>[];
      for (final locale in ['en', 'ru']) {
        final arb = File('l10n/app_$locale.arb');
        final catalog =
            jsonDecode(arb.readAsStringSync()) as Map<String, dynamic>;
        for (final key in [..._russianCatalogCopy.keys, ..._pluralKeys]) {
          final value = catalog[key];
          if (value is! String || value.trim().isEmpty)
            missing.add('${arb.path}: $key');
        }
        if (locale == 'ru') {
          for (final MapEntry(key: key, value: copy)
              in _russianCatalogCopy.entries) {
            expect(catalog[key], copy, reason: 'Russian translation of $key');
          }
        }
      }
      expect(missing, isEmpty);

      final ru = lookupL10n(const Locale('ru'));
      expect(ru.postDraftEdited(ru.relativeTimeHoursAgo(2)), ruDraftEdited);
      expect(ru.postCardForwardedVia('Joris'), ruForwardedViaJoris);
      expect(ru.postCardEndedOn('4 дек.'), ruEndedDecember4);
      expect(ru.postsSummaryActive(2), '2 активных · каждый до 3 дней');
      expect(ru.postsSummaryDrafts(2), '2 черновика');
      expect(ru.postsSummaryMine(2), '2 ваших поста');
      expect(ru.postCardReplies(3), '3 ответа');
      expect(ru.postCardNewReplies(1), '1 новый');
      expect(ru.postRemainingSpokenDays(2), 'осталось 2 дня');
      expect(ru.postRemainingSpokenHours(2), 'осталось 2 часа');
      expect(ru.postRemainingSpokenMinutes(2), 'осталось 2 минуты');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
