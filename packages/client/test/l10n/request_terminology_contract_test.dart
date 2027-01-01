import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

void main() {
  final enArb =
      jsonDecode(
            File('l10n/app_en.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final ruArb =
      jsonDecode(
            File('l10n/app_ru.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;

  test('ARB values do not use internal beacon/room product nouns', () {
    for (final entry in enArb.entries) {
      if (entry.key.startsWith('@') || entry.value is! String) {
        continue;
      }
      final v = entry.value as String;
      expect(
        RegExp(r'\b[Bb]eacon\b|\bbeacons\b|\bBeacons\b').hasMatch(v),
        isFalse,
        reason: 'app_en.arb ${entry.key}',
      );
      expect(
        RegExp(r'\b[Rr]oom\b|\broom\b').hasMatch(v),
        isFalse,
        reason: 'app_en.arb ${entry.key} room',
      );
    }
    for (final entry in ruArb.entries) {
      if (entry.key.startsWith('@') || entry.value is! String) {
        continue;
      }
      final v = entry.value as String;
      expect(
        RegExp('маяк|мяк', caseSensitive: false).hasMatch(v),
        isFalse,
        reason: 'app_ru.arb ${entry.key}',
      );
      expect(
        RegExp('комнат', caseSensitive: false).hasMatch(v),
        isFalse,
        reason: 'app_ru.arb ${entry.key} room',
      );
    }
  });

  test('ARB locales contain the same keys', () {
    final enKeys = enArb.keys.where((k) => !k.startsWith('@')).toSet();
    final ruKeys = ruArb.keys.where((k) => !k.startsWith('@')).toSet();
    expect(ruKeys.difference(enKeys), isEmpty, reason: 'keys only in ru');
    expect(enKeys.difference(ruKeys), isEmpty, reason: 'keys only in en');
  });

  test('ARB values do not look like internal snake_case keys', () {
    final snakeCase = RegExp(r'^[a-z0-9]+(_[a-z0-9]+)+$');
    void check(String file, Map<String, dynamic> arb) {
      for (final entry in arb.entries) {
        if (entry.key.startsWith('@') || entry.value is! String) {
          continue;
        }
        final v = (entry.value as String).trim();
        expect(
          snakeCase.hasMatch(v),
          isFalse,
          reason: '$file ${entry.key} => "$v"',
        );
      }
    }

    check('app_en.arb', enArb);
    check('app_ru.arb', ruArb);
  });

  test('core labels use Request / запрос', () {
    final en = L10nEn();
    final ru = L10nRu();
    expect(en.beaconsTitle.toLowerCase(), contains('request'));
    expect(en.beaconViewTitle.toLowerCase(), contains('request'));
    expect(en.myWorkEmptyActiveCreateCta.toLowerCase(), contains('request'));
    expect(ru.beaconsTitle.toLowerCase(), contains('запрос'));
  });

  test('the My Work action opens a Request discussion in both locales', () {
    final copy = (en: L10nEn().myWorkOpenChat, ru: L10nRu().myWorkOpenChat);
    expect(copy, (en: 'Open discussion', ru: 'Открыть обсуждение'));
    expect(copy.en.toLowerCase(), isNot(contains('chat')));
    expect(copy.ru.toLowerCase(), isNot(contains('чат')));
    expect(enArb['myWorkOpenChat'], copy.en);
    expect(ruArb['myWorkOpenChat'], copy.ru);
  });

  test('the My Work empty state invites users to browse Chats', () {
    final copy = (
      en: L10nEn().myWorkEmptyBrowsePosts,
      ru: L10nRu().myWorkEmptyBrowsePosts,
    );
    expect(copy, (en: 'Browse Chats', ru: 'Посмотреть чаты'));
    expect(copy.ru, contains('чаты'));
    expect(copy.ru, isNot(contains('публикац')));
    expect(enArb['myWorkEmptyBrowsePosts'], copy.en);
    expect(ruArb['myWorkEmptyBrowsePosts'], copy.ru);
  });

  test('Overview baton asks are in the discussion, not in the chat', () {
    final en = L10nEn();
    final ru = L10nRu();
    expect(en.requestYouBatonAsks(1), '1 ask in the discussion');
    expect(en.requestYouBatonAsks(2), '2 asks in the discussion');
    expect(ru.requestYouBatonAsks(1), '1 просьба в обсуждении');
    expect(ru.requestYouBatonAsks(2), '2 просьбы в обсуждении');
    expect(ru.requestYouBatonAsks(5), '5 просьб в обсуждении');
  });

  test('New chat, the object and the destination use the same term', () {
    final en = L10nEn();
    final ru = L10nRu();
    for (final (key, enGenerated, ruGenerated, english, russian) in [
      (
        'postCreateMenuPost',
        en.postCreateMenuPost,
        ru.postCreateMenuPost,
        'Chat',
        'Чат',
      ),
      (
        'activityTabConversations',
        en.activityTabConversations,
        ru.activityTabConversations,
        'Chats',
        'Чаты',
      ),
      (
        'postsTabNewPost',
        en.postsTabNewPost,
        ru.postsTabNewPost,
        'New chat',
        'Новый чат',
      ),
    ]) {
      expect(
        [enArb[key], ruArb[key], enGenerated, ruGenerated],
        [english, russian, english, russian],
        reason: key,
      );
    }
  });

  test('Request discussions stay distinct for members coming from Chats', () {
    final en = L10nEn();
    final ru = L10nRu();
    expect(en.labelBeaconTabChat, 'Discussion');
    expect(ru.labelBeaconTabChat, 'Обсуждение');
    expect(en.postOriginCardBody, contains('request discussion'));
    expect(ru.postOriginCardBody, contains('обсуждении запроса'));
    expect(en.postOriginLeaveChat, 'Leave discussion');
    expect(ru.postOriginLeaveChat, 'Выйти из обсуждения');
  });

  test('the empty Post reply prompt avoids conversation terminology', () {
    final en = enArb['postRoomEmptyRepliesHint'] as String;
    final ru = ruArb['postRoomEmptyRepliesHint'] as String;
    expect(ru.toLowerCase(), isNot(contains('разговор')));
    expect(ru.toLowerCase(), isNot(contains('беседа')));
    expect(en, isNot('Start the conversation below.'));
    expect(en.toLowerCase(), isNot(contains('conversation')));
  });

  test('Chat actions avoid the internal Post name', () {
    const keys = [
      'postMenuLeave',
      'postLeaveConfirmTitle',
      'postDeleteConfirmBody',
      'postParticipantsInConversation',
      'postChatReadOnlyHint',
    ];
    for (final key in keys) {
      final en = enArb[key] as String;
      final ru = ruArb[key] as String;
      expect(en.toLowerCase(), contains('chat'), reason: key);
      expect(en.toLowerCase(), isNot(contains('post')), reason: key);
      expect(en.toLowerCase(), isNot(contains('conversation')), reason: key);
      expect(ru.toLowerCase(), contains('чат'), reason: key);
      expect(ru.toLowerCase(), isNot(contains('пост')), reason: key);
      expect(ru.toLowerCase(), isNot(contains('разговор')), reason: key);
    }
  });

  group('Read-only Post copy:', () {
    const title = 'Ladder';
    final en = L10nEn();
    final ru = L10nRu();
    for (final (language, arb, archive, closed) in [
      (
        'en',
        enArb,
        en.postArchivedComposerHint,
        en.roomPostClosedNotice(title),
      ),
      (
        'ru',
        ruArb,
        ru.postArchivedComposerHint,
        ru.roomPostClosedNotice(title),
      ),
    ]) {
      final russian = language == 'ru';
      final forbidden = russian
          ? RegExp('разговор|(?:^|[^а-яё])пост', caseSensitive: false)
          : RegExp(r'\b(?:conversation|post)', caseSensitive: false);
      void expectPostAndRequest(String copy) {
        final lowercase = copy.toLowerCase();
        expect(lowercase, contains(russian ? 'чат' : 'chat'));
        expect(lowercase, contains(russian ? 'запрос' : 'request'));
        expect(copy, isNot(matches(forbidden)));
      }

      test('archive hint explains why and where to continue ($language)', () {
        expect(archive, arb['postArchivedComposerHint']);
        expectPostAndRequest(archive);
        final copy = archive.toLowerCase();
        expect(copy, contains(russian ? 'архив' : 'archiv'));
        // A no-writing expression must relate the restriction to writing or
        // replying, not just put unrelated words somewhere in the hint.
        final write = russian
            ? '(?:писа|напиш|ответ)'
            : '(?:writ|posting|repl)';
        final restriction = russian
            ? '(?:нельзя|невозмож|недоступ|запрещ|не (?:мож|принима|получ))'
            : '(?:can.t|cannot|no longer|not |no |disabled|closed to)';
        final readOnly = russian ? 'только для чтени' : 'read.only';
        expect(
          copy,
          matches(
            '$readOnly|$restriction[^.!?]*$write|$write[^.!?]*$restriction',
          ),
        );
        final continuation = russian
            ? '(?:продолж|дальше|перей|переход|перен|возобнов)'
            : '(?:continu|resume|carry on|keep|pick up|move|go to)';
        final request = russian ? 'запрос' : 'request';
        expect(
          copy,
          matches(
            '$continuation[^.!?]*$request|$request[^.!?]*$continuation',
          ),
        );
      });

      test('closed notice names the destination Request ($language)', () {
        final template = arb['roomPostClosedNotice'] as String;
        expect(template, contains('{title}'));
        expect(closed, template.replaceAll('{title}', title));
        expectPostAndRequest(closed);
        expect(
          closed.toLowerCase(),
          matches(russian ? '(?:закры|заверш)' : r'\b(?:clos|end|finish)'),
        );
        expect(closed, contains(title));
      });
    }
  });
}
