import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/inbox/ui/bloc/posts_cubit.dart'
    show PostsFilter;

final _ru = lookupL10n(const Locale('ru'));
final _catalog =
    jsonDecode(File('l10n/app_ru.arb').readAsStringSync())
        as Map<String, dynamic>;

// Fall back to the intended copy while the messages have not been added, so
// widget baselines fail on what they render, not on a missing fixture. The
// catalog test independently requires every new key in both input catalogs.
String _message(String key, String pending) =>
    _catalog[key] as String? ?? pending;

String get ruDraftEyebrow => _message('postDraftEyebrow', 'Черновик');
String get ruDraftEdited => _message(
  'postDraftEdited',
  'Изменён {age}',
).replaceAll('{age}', _ru.relativeTimeHoursAgo(2));
String get ruDraftUntitled =>
    _message('postDraftUntitled', 'Черновик без названия');
String get ruDraftContinue => _message('postDraftContinue', 'Продолжить');
String get ruArchivedTag => _message('postArchivedTag', 'в архиве');
String get ruEndedDecember4 => _message(
  'postCardEndedOn',
  'Завершён {date}',
).replaceAll('{date}', '4 дек.');
String get ruView => _message('postCardView', 'Посмотреть');
String get ruClosedMarker => _ru.postClosedMarker;

String get ruActiveEmptyTitle =>
    _message('postsEmptyActiveTitle', 'Нет активных постов');
final ruPostsEmpty = <PostsFilter, (String, String?)>{
  PostsFilter.active: (
    ruActiveEmptyTitle,
    _message(
      'postsEmptyActiveBody',
      'Поделитесь чем-нибудь с людьми, которым доверяете. Посты доступны до 3 дней.',
    ),
  ),
  PostsFilter.authored: (
    _message('postsEmptyMineTitle', 'У вас пока нет постов'),
    null,
  ),
  PostsFilter.drafts: (
    _message('postsEmptyDraftsTitle', 'Нет черновиков'),
    _message(
      'postsEmptyDraftsBody',
      'Здесь появятся посты, сохранённые без публикации.',
    ),
  ),
  PostsFilter.archived: (
    _message('postsEmptyArchivedTitle', 'Нет архивных постов'),
    _message(
      'postsEmptyArchivedBody',
      'Здесь появятся посты, срок которых истёк.',
    ),
  ),
};
