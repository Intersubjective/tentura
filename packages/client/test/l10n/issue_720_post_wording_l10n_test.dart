import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

// Creation and management actions use the same name as the destination.
//
// Run from packages/client: the ARB files are read by relative path.
Map<String, dynamic> _arb(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

const _postKeys = [
  'postParticipantsInConversation',
  'postMenuLeave',
  'postLeaveConfirmTitle',
  'postDeleteConfirmBody',
  'postChatReadOnlyHint',
  'postStartedByLine',
  'postStartedByLineWithNote',
];

void main() {
  final en = _arb('l10n/app_en.arb');
  final ru = _arb('l10n/app_ru.arb');

  test(
    'creation and management actions name the chat',
    () {
      const expected = {
        'postParticipantsInConversation': (
          'In the chat · {count}',
          'В чате · {count}',
        ),
        'postMenuLeave': ('Leave chat', 'Выйти из чата'),
        'postLeaveConfirmTitle': ('Leave chat?', 'Выйти из чата?'),
        'postDeleteConfirmBody': (
          'The chat and all its messages will be deleted permanently.',
          'Чат и все его сообщения будут удалены без возможности восстановления.',
        ),
        'postChatReadOnlyHint': (
          'This chat is read-only',
          'Этот чат доступен только для чтения',
        ),
        'postStartedByLine': (
          '{name} sent you this chat',
          '{name} отправил(а) вам этот чат',
        ),
        'postStartedByLineWithNote': (
          '{name} sent you this chat: “{note}”',
          '{name} отправил(а) вам этот чат: «{note}»',
        ),
      };
      for (final MapEntry(key: key, value: (english, russian))
          in expected.entries) {
        expect(en[key], english, reason: 'English $key');
        expect(ru[key], russian, reason: 'Russian $key');
      }
      expect(
        [
          en['postsTabNewPost'],
          ru['postsTabNewPost'],
          L10nEn().postsTabNewPost,
          L10nRu().postsTabNewPost,
        ],
        ['New chat', 'Новый чат', 'New chat', 'Новый чат'],
      );
    },
  );

  test('the participants sheet says In the chat / В чате', () {
    expect(L10nEn().postParticipantsInConversation(3), 'In the chat · 3');
    expect(L10nRu().postParticipantsInConversation(3), 'В чате · 3');
  });

  test('Chat copy avoids the internal Post name in every locale', () {
    for (final key in _postKeys) {
      final e = (en[key] as String).toLowerCase();
      final r = (ru[key] as String).toLowerCase();
      expect(e, contains('chat'), reason: 'en $key');
      expect(e, isNot(contains('post')), reason: 'en $key');
      expect(r, contains('чат'), reason: 'ru $key');
      expect(r, isNot(contains('пост')), reason: 'ru $key');
    }
  });

  test('guard: the sent-you line still is not a forward', () {
    expect(en['postStartedByLine'], '{name} sent you this chat');
    expect(ru['postStartedByLine'] as String, isNot(contains('переслал')));
  });
}
