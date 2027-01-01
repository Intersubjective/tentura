import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/widget/activity_event_subcard_block.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

// #736 (returned four times; ichorid's 2026-10-31 diagnosis): the server
// often titles a receipt with the actor's name only, and the Updates row
// kept a non-canned title as its headline, so a forward read «Q1031 Alice»
// and nothing else. Every headline now comes from the event (presentation
// key + payload); the title is data.
//
// The keys are read from the server's own `_presentationKey` switch, so a
// key added there without a client line fails here.

const _policyRel = 'server/lib/domain/attention/attention_policy.dart';

/// The server file, found from wherever `flutter test` runs (the client
/// package, the repo root, or a parent of either).
File _policyFile() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    for (final candidate in [
      File('${dir.path}/../$_policyRel'),
      File('${dir.path}/packages/$_policyRel'),
    ]) {
      if (candidate.existsSync()) return candidate;
    }
    dir = dir.parent;
  }
  throw StateError('cannot find $_policyRel from ${Directory.current.path}');
}

/// (eventType, presentationKey) for every arm of the server's switch,
/// role variants included.
List<(String, String)> _serverKeys() {
  final source = _policyFile().readAsStringSync();
  final start = source.indexOf('String _presentationKey(');
  if (start < 0) throw StateError('server switch moved: $_policyRel');
  final body = source.substring(start, source.indexOf('};', start));
  final pairs = <(String, String)>[];
  for (final arm in body.split('AttentionEventType.').skip(1)) {
    final type = RegExp(r'^(\w+)').firstMatch(arm)!.group(1)!;
    for (final m in RegExp("'([a-z_]+)'").allMatches(arm)) {
      pairs.add((type, m.group(1)!));
    }
  }
  return pairs;
}

/// What each key's row says when the server title is the bare name «Bob».
const _expectedEn = {
  'author_invite_accepted': 'Bob accepted your invite',
  'author_invite_declined': "Bob can't make it",
  'author_invite_received': 'Bob asks you to help',
  'baton_all_answered': "Everyone answered your «Who'll take it?»",
  'baton_asked': 'Bob asks if you can help',
  'baton_partner_asked': 'Bob wants to take it on together with you',
  'baton_partner_answered': "Bob can't join you. Answer again",
  'baton_taken': 'You took it: Bring gloves',
  'beacon_hierarchy_status_changed': 'Linked request status changed',
  'blocker_opened': 'Blocker opened',
  'blocker_resolved': 'Blocker resolved',
  'closure_cancelled': 'Bob cancelled the closing',
  'closure_draft_reminder': 'Finish your review',
  'closure_finalized': 'Request closed',
  'closure_opened': 'Time to sum up',
  'closure_opened_bookmark_only': 'Time to sum up',
  'commitment_accepted': 'Commitment accepted',
  'commitment_cancelled': 'Commitment cancelled',
  'commitment_redirected': 'Reassigned to you',
  'commitment_released': 'Bob ended your participation',
  'commitment_resolved': 'Commitment resolved',
  'coordination_changed': 'Bob updated the coordination: Bring gloves',
  'deadline_changed': 'Deadline changed',
  'deadline_reminder': 'Deadline reminder',
  'forward_declined': "Bob can't help",
  'forward_helped': 'Your forward helped',
  'help_offer_submitted': 'Bob offered help',
  'help_withdrawn': 'Bob withdrew their help offer',
  'invite_accepted': 'Bob accepted your invite',
  'mutual_connection_formed': 'You and Bob are now connected',
  'needs_me': 'Asked of you',
  'obligation_ended': 'Final check ended',
  'offer_accepted': 'Bob accepted your offer',
  'offer_declined': 'Bob declined your offer',
  'offer_removed': 'Bob removed you from the discussion',
  'plan_cant_make': "Bob can't make «Bring gloves»",
  'plan_change_pending': 'Bob changed your step «Bring gloves»',
  'plan_edited': 'Changed the plan',
  'plan_step_done': 'Step done',
  'plan_step_due': 'Your step has started',
  'plan_step_late': 'A step is running late',
  'plan_step_overdue': 'Your step is overdue',
  'plan_step_reminder': 'Your step starts soon',
  'plan_step_turn': 'Your turn: the previous step is done',
  'plan_step_unassigned': 'A step has no assignee',
  'post_expiring_soon': 'Your chat expires soon',
  'post_first_response': 'Bob replied in your chat',
  'post_request_created': 'Request created',
  'promise_made': 'New promise',
  'promise_withdrawn': 'Promise withdrawn',
  'relay_received': 'Bob forwarded a request to you',
  'request_stale': 'Your request has gone quiet',
  'request_status_changed': 'Request status changed',
  'room_message_posted': 'Bob wrote to you',
  'stale_reminder': 'Still needs attention',
};

const _expectedRu = {
  'author_invite_accepted': 'Bob принял(а) приглашение',
  'author_invite_declined': 'Bob не сможет',
  'author_invite_received': 'Bob зовёт вас помочь',
  'baton_all_answered': 'Все ответили на ваше «Кто возьмётся?»',
  'baton_asked': 'Bob спрашивает, сможете ли вы помочь',
  'baton_partner_asked': 'Bob предлагает взяться вместе',
  'baton_partner_answered': 'Bob не сможет присоединиться. Ответьте ещё раз',
  'baton_taken': 'Вы взялись: Bring gloves',
  'beacon_hierarchy_status_changed': 'Статус связанного запроса изменился',
  'blocker_opened': 'Открыт блокер',
  'blocker_resolved': 'Блокер закрыт',
  'closure_cancelled': 'Bob отменил(а) подведение итогов',
  'closure_draft_reminder': 'Завершите свою оценку',
  'closure_finalized': 'Запрос закрыт',
  'closure_opened': 'Пора подвести итоги',
  'closure_opened_bookmark_only': 'Пора подвести итоги',
  'commitment_accepted': 'Обязательство принято',
  'commitment_cancelled': 'Обязательство отменено',
  'commitment_redirected': 'Переназначено на вас',
  'commitment_released': 'Bob завершил(а) ваше участие',
  'commitment_resolved': 'Обязательство закрыто',
  'coordination_changed': 'Bob: договорённости изменились — Bring gloves',
  'deadline_changed': 'Срок изменён',
  'deadline_reminder': 'Напоминание о сроке',
  'forward_declined': 'Bob не может помочь',
  'forward_helped': 'Ваша пересылка помогла',
  'help_offer_submitted': 'Bob предложил(а) помощь',
  'help_withdrawn': 'Bob: предложение помощи отозвано',
  'invite_accepted': 'Bob принял(а) приглашение',
  'mutual_connection_formed': 'Вы и Bob теперь на связи',
  'needs_me': 'Просьба к вам',
  'obligation_ended': 'Подведение итогов закончилось',
  'offer_accepted': 'Bob принял(а) ваше предложение',
  'offer_declined': 'Bob отклонил(а) ваше предложение',
  'offer_removed': 'Bob убрал(а) вас из обсуждения',
  'plan_cant_make': 'Bob не успевает к шагу «Bring gloves»',
  'plan_change_pending': 'Bob изменил(а) ваш шаг «Bring gloves»',
  'plan_edited': 'Правка плана',
  'plan_step_done': 'Шаг выполнен',
  'plan_step_due': 'Ваш шаг начался',
  'plan_step_late': 'Шаг опаздывает',
  'plan_step_overdue': 'Ваш шаг просрочен',
  'plan_step_reminder': 'Скоро начнётся ваш шаг',
  'plan_step_turn': 'Ваш ход: предыдущий шаг выполнен',
  'plan_step_unassigned': 'У шага нет исполнителя',
  'post_expiring_soon': 'Ваш чат скоро закроется',
  'post_first_response': 'Bob ответил(а) в вашем чате',
  'post_request_created': 'Запрос создан',
  'promise_made': 'Новое обещание',
  'promise_withdrawn': 'Обещание отозвано',
  'relay_received': 'Bob переслал(а) вам запрос',
  'request_stale': 'В вашем запросе стало тихо',
  'request_status_changed': 'Статус запроса изменился',
  'room_message_posted': 'Bob написал(а) вам',
  'stale_reminder': 'Всё ещё ждёт внимания',
};

UpdatesFeedRowCopy _row(L10n l10n, String eventType, String key) =>
    resolveUpdatesFeedRowCopy(
      title: 'Bob',
      body: '',
      presentationKey: key,
      presentationPayloadJson: jsonEncode({
        'eventType': eventType,
        'personal': true,
        'actorUserId': 'u-bob',
        'beaconId': 'B1',
        'beaconTitle': 'Garden cleanup',
        'excerpt': 'Bring gloves',
      }),
      l10n: l10n,
    );

void main() {
  final en = L10nEn();
  final ru = L10nRu();
  late final keys = _serverKeys();

  test('the server switch was read (guard)', () {
    expect(keys.length, greaterThanOrEqualTo(50));
    expect(keys.map((k) => k.$2), contains('closure_opened_bookmark_only'));
  });

  test('every server key has an expected line (coverage map)', () {
    for (final (_, key) in keys) {
      expect(_expectedEn.keys, contains(key), reason: key);
      expect(_expectedRu.keys, contains(key), reason: key);
    }
  });

  for (final (l10n, expected) in <(L10n, Map<String, String>)>[
    (en, _expectedEn),
    (ru, _expectedRu),
  ]) {
    test('${l10n.localeName}: a bare-name title never is the headline; '
        'each key reads as its event', () {
      for (final (type, key) in keys) {
        final copy = _row(l10n, type, key);
        expect(copy.headline, expected[key], reason: key);
        expect(copy.headline, isNot('Bob'), reason: key);
      }
    });

    test('${l10n.localeName}: an accepted partner answer reads as joining '
        'the taker', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Bob',
        body: '',
        presentationKey: 'baton_partner_answered',
        presentationPayloadJson: jsonEncode({
          'eventType': 'batonPartnerAnswered',
          'personal': true,
          'accepted': true,
          'excerpt': 'Bring gloves',
        }),
        l10n: l10n,
      );
      expect(
        copy.headline,
        l10n.localeName == 'ru'
            ? 'Bob возьмётся вместе с вами'
            : 'Bob will take it on with you',
      );
    });

    test('${l10n.localeName}: a partner invitation names the inviter and '
        'carries the ask', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Server title',
        body: '',
        presentationKey: 'baton_partner_asked',
        presentationPayloadJson: jsonEncode({
          'eventType': 'batonPartnerAsked',
          'personal': true,
          'excerpt': 'Bring gloves',
        }),
        l10n: l10n,
        actorName: 'Bob',
      );
      expect(
        copy.headline,
        l10n.localeName == 'ru'
            ? 'Bob предлагает взяться вместе'
            : 'Bob wants to take it on together with you',
      );
      expect(copy.body, 'Bring gloves');
    });

    test('${l10n.localeName}: a declined partner answer asks to answer '
        'again', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Server title',
        body: '',
        presentationKey: 'baton_partner_answered',
        presentationPayloadJson: jsonEncode({
          'eventType': 'batonPartnerAnswered',
          'personal': true,
          'accepted': false,
          'excerpt': 'Bring gloves',
        }),
        l10n: l10n,
        actorName: 'Bob',
      );
      expect(
        copy.headline,
        l10n.localeName == 'ru'
            ? 'Bob не сможет присоединиться. Ответьте ещё раз'
            : "Bob can't join you. Answer again",
      );
    });

    test('${l10n.localeName}: an unknown key reads as a generic event', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Bob',
        body: '',
        presentationKey: 'some_future_key',
        presentationPayloadJson: '{"eventType":"someFutureKey"}',
        l10n: l10n,
      );
      expect(copy.headline, l10n.updatesFallbackTitleGeneric);
    });

    test('${l10n.localeName}: a Questions message names the event, not '
        'just the asker', () {
      final copy = resolveUpdatesFeedRowCopy(
        title: 'Bob',
        body: '',
        presentationKey: 'room_message_posted',
        presentationPayloadJson:
            '{"eventType":"roomMessagePosted","coordinationItemId":"Q1"}',
        l10n: l10n,
      );
      expect(copy.headline, l10n.updatesQuestionsMessageFrom('Bob'));
    });
  }

  test('literal lines for the forward (guard on the wording)', () {
    expect(_expectedEn['relay_received'], 'Bob forwarded a request to you');
    expect(_expectedRu['relay_received'], 'Bob переслал(а) вам запрос');
  });

  // The pair form of baton_taken names the partner, who is not in the
  // receipt's text: the client resolves `withUserId` to a known profile.
  for (final (locale, expected) in [
    ('en', 'You and Xenia took it: Bring gloves'),
    ('ru', 'Вы и Xenia взялись: Bring gloves'),
  ]) {
    testWidgets('$locale: a pair baton_taken headline names the partner and '
        'the ask', (tester) async {
      final receipt = AttentionReceipt(
        id: 'r1',
        category: 'coordination',
        kind: 'batonTaken',
        priority: 'normal',
        title: 'Bob',
        body: '',
        actionUrl: '/#/',
        createdAt: DateTime.utc(2026, 10, 5),
        collapsedCount: 1,
        presentationKey: 'baton_taken',
        presentationPayloadJson: jsonEncode({
          'eventType': 'batonTaken',
          'personal': false,
          'withUserId': 'u-xenia',
          'excerpt': 'Bring gloves',
        }),
        actorUserId: 'u-bob',
        beaconId: 'B1',
        surface: AttentionSurface.activity,
      );
      await tester.binding.setSurfaceSize(const Size(600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        BlocProvider<ScreenCubit>.value(
          value: ScreenCubit.local(FakeUiEffectPort()),
          child: MaterialApp(
            locale: Locale(locale),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(600, 900)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: ActivityEventSubcardBlock(
                    eventTotal: 1,
                    eventsPreview: [receipt],
                    actors: const {
                      'u-bob': Profile(id: 'u-bob', displayName: 'Bob'),
                      'u-xenia': Profile(id: 'u-xenia', displayName: 'Xenia'),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.textContaining(expected, findRichText: true),
        findsOneWidget,
      );
    });
  }
}
