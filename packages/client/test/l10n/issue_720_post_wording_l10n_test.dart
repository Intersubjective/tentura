import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

// Creating a Post starts a chat; the destination, the Post itself, and its
// management actions still name the Post.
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
    'the Post creation action says New post while Post management copy stays unchanged',
    () {
      const expected = {
        'postParticipantsInConversation': (
          'In the post · {count}',
          'В посте · {count}',
        ),
        'postMenuLeave': ('Leave post', 'Выйти из поста'),
        'postLeaveConfirmTitle': ('Leave post?', 'Выйти из поста?'),
        'postDeleteConfirmBody': (
          'The post and all its messages will be deleted permanently.',
          'Пост и все его сообщения будут удалены без возможности восстановления.',
        ),
        'postChatReadOnlyHint': (
          'This post is read-only',
          'Этот пост доступен только для чтения',
        ),
        'postStartedByLine': (
          '{name} sent you this post',
          '{name} отправил(а) вам этот пост',
        ),
        'postStartedByLineWithNote': (
          '{name} sent you this post: “{note}”',
          '{name} отправил(а) вам этот пост: «{note}»',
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
        ['New post', 'Новый пост', 'New post', 'Новый пост'],
      );
    },
  );

  test('the participants sheet says In the post / В посте', () {
    expect(L10nEn().postParticipantsInConversation(3), 'In the post · 3');
    expect(L10nRu().postParticipantsInConversation(3), 'В посте · 3');
  });

  test('Post copy names the post, not a chat, in every locale', () {
    for (final key in _postKeys) {
      final e = (en[key] as String).toLowerCase();
      final r = (ru[key] as String).toLowerCase();
      expect(e, contains('post'), reason: 'en $key');
      expect(e, isNot(contains('chat')), reason: 'en $key');
      expect(r, contains('пост'), reason: 'ru $key');
      expect(r, isNot(contains('чат')), reason: 'ru $key');
    }
  });

  test('guard: the sent-you line still is not a forward', () {
    expect(en['postStartedByLine'], '{name} sent you this post');
    expect(ru['postStartedByLine'] as String, isNot(contains('переслал')));
  });
}
