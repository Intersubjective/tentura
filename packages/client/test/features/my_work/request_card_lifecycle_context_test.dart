// Requests card header composition: one short sentence-case lifecycle above
// the title ("Ищем помощь", not "ИЩЕМ ПОМОЩЬ · НЕТ ПРЕДЛОЖЕНИЙ"), then the
// title, then one context line ("Пока нет предложений", the inactivity span or
// the latest preview), then the people. The age of one event is shown once:
// the inactivity span stays only while no preview already carries that age.
//
// Every card here comes from the real path: a MyWorkInit wire response →
// Ferry → MyWorkRepository → MyWorkCase → MyWorkCubit → MyWorkScreen.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_latest_message_line.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_obligation_block.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../beacon_view/beacon_view_case_test_support.dart'
    show FakeBeaconDisplayRepository;
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _requestId = 'Bladder000001';
const _title = 'Need a ladder';
const _helperId = 'Uhelper00001';
const _otherAuthor = 'Ualice000001';
const _en = Locale('en');
const _ru = Locale('ru');

/// RU and EN inactivity copy for a 34-day quiet Request.
final _quiet34 = RegExp(
  'нет активности 34 дня|quiet 34d',
  caseSensitive: false,
);
final _quietAny = RegExp(r'нет активности|quiet \d', caseSensitive: false);

Map<String, Object?> _user(String id, String name) => {
  '__typename': 'user',
  'id': id,
  'display_name': name,
  'description': '',
  'scores': <Object>[],
};

Map<String, Object?> _aggregate(String type, [int count = 0]) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': count},
};

String _iso(DateTime at) => at.toUtc().toIso8601String();

/// An authored open Request as MyWorkInit sends it.
Map<String, Object?> _request({
  required DateTime now,
  Duration age = const Duration(minutes: 15),
  bool admitted = false,
  int offers = 0,
  BeaconStatus status = BeaconStatus.open,
  String title = _title,
  bool own = true,
  bool canForward = false,
}) => {
  '__typename': 'beacon',
  'id': _requestId,
  'title': title,
  'description': '',
  'needs': '',
  'tags': '',
  'status': status.smallintValue,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'viewer_can_forward': canForward,
  'created_at': _iso(now.subtract(age + const Duration(minutes: 5))),
  'updated_at': _iso(now.subtract(age)),
  'status_changed_at': _iso(now.subtract(age)),
  'beacon_images': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': [
    for (var i = 0; i < offers; i++)
      {
        '__typename': 'beacon_help_offer',
        'offer_kind': 0,
        'user': _user('Uofferer000$i', 'Offerer $i'),
      },
  ],
  // The pending offers as the wire counts them (status 0).
  'active_help_offers': [
    for (var i = 0; i < offers; i++)
      {'__typename': 'beacon_help_offer', 'user_id': 'Uofferer000$i'},
  ],
  'participant_help_offers': <Object>[],
  'post_draft_attachments': <Object>[],
  'admitted_helpers': [
    if (admitted)
      {'__typename': 'beacon_admitted_helper', 'user': _user(_helperId, 'Bob')},
  ],
  'help_offers_aggregate': _aggregate('beacon_help_offer', offers),
  'unanswered_help_offers': _aggregate('beacon_help_offer', offers),
  'admitted_helpers_aggregate': _aggregate(
    'beacon_admitted_helper',
    admitted ? 1 : 0,
  ),
  'author': own
      ? _user(requestsTestViewerId, requestsTestViewerName)
      : _user(_otherAuthor, 'Alice'),
};

/// A plan update by the helper at [request]'s last activity, as
/// MyWorkLastActivityEvent sends it: the same event the inactivity span
/// measures from.
Map<String, Object?> _planUpdateAtLastActivity(Map<String, Object?> request) =>
    {
      '__typename': 'v2_MyWorkLastActivityEventRow',
      'beaconId': _requestId,
      'id': 'plan-update-1',
      'type': BeaconActivityEventTypeBits.planUpdated,
      'actorId': _helperId,
      'actorTitle': 'Bob',
      'createdAt': request['updated_at'],
    };

MyWorkBeaconAttention _offerDecision(DateTime now) => MyWorkBeaconAttention(
  beaconId: _requestId,
  unseenCount: 0,
  liveObligations: [
    AttentionReceipt(
      id: 'offer-Uofferer0000',
      category: 'coordination',
      kind: 'helpOfferSubmitted',
      priority: 'normal',
      title: 'Offerer 0',
      body: 'I can lend one',
      actionUrl: '/#/',
      createdAt: now,
      collapsedCount: 1,
      presentationKey: 'help_offer_submitted',
      presentationPayloadJson: '{}',
      surface: AttentionSurface.myWork,
      beaconId: _requestId,
      targetEntityId: 'Uofferer0000',
      requiresAction: true,
    ),
  ],
);

Future<void> _withCard(
  WidgetTester tester,
  Map<String, Object?> request,
  FutureOr<void> Function(Finder card, L10n l10n) check, {
  required DateTime now,
  Map<String, Object?>? lastEvent,
  InboxRoomCardHints? roomHints,
  MyWorkBeaconAttention? attention,
  Locale locale = _en,
  Size size = requestsPhone,
  double textScale = 1,
  bool helping = false,
}) async {
  // withClock drives the card, but the latest message follows the live ticker.
  RelativeTimestampTicker.debugClock = () => now;
  addTearDown(() => RelativeTimestampTicker.debugClock = null);
  final sent = <WireSent>[];
  final realtime = buildTestRealtimeSync();
  final attentionCase = buildStubAttentionCase(
    realtimeSyncCase: realtime.case_,
    repository: StubAttentionRepository()..myWorkAttentionResult = [?attention],
  );
  addTearDown(realtime.port.dispose);
  addTearDown(attentionCase.dispose);
  await tester.runAsync(
    () => withRemoteWire(
      {
        'MyWorkInit': {
          '__typename': 'query_root',
          'authoredNonArchived': [if (!helping) request],
          // The viewer's own help offer on someone else's Request.
          'helpOfferedNonArchived': [
            if (helping)
              {
                '__typename': 'beacon_help_offer',
                'updated_at': request['updated_at'],
                'message': 'I can lend one',
                'stake_state': 1,
                'beacon': {...request, 'forward_edges': <Object>[]},
              },
          ],
          'obligationBeacons': <Object>[],
          'archivedIdHints': <Object>[],
        },
        'MyWorkLastActivityEvent': {
          '__typename': 'query_root',
          'myWorkLastActivityEvent': [?lastEvent],
        },
      },
      sent,
      (remote) async {
        final desk = MyWorkCubit(
          userId: requestsTestViewerId,
          myWorkCase: buildTestMyWorkCase(
            repo: MyWorkRepository(remote),
            attentionCase: attentionCase,
            realtimeSyncCase: realtime.case_,
            displayRepo: FakeBeaconDisplayRepository(),
            roomHints: FakeRoomHints()
              ..hintsByBeaconId = {_requestId: ?roomHints},
          ),
        );
        try {
          final loaded = await desk.stream
              .firstWhere((state) => state.firstLoadDone || state.hasError)
              .timeout(const Duration(seconds: 8));
          expect(loaded.loadError, isNull);
          expect(
            sent.map((entry) => entry.operationName),
            contains('MyWorkInit'),
          );
          await withClock(Clock.fixed(now), () async {
            await mountRequests(
              tester,
              desk,
              size: size,
              locale: locale,
              textScale: textScale,
            );
            expect(find.byType(MyWorkScreen), findsOneWidget);
            final title = find.text(request['title']! as String);
            expect(title, findsOneWidget);
            final card = find.ancestor(
              of: title,
              matching: find.byType(BeaconCardShell),
            );
            expect(card, findsOneWidget);
            await check(card, L10n.of(tester.element(card))!);
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
        }
      },
      useSeedAuth: kIsWeb,
    ),
  );
}

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _text(Finder card, String text) =>
    _in(card, find.text(text, findRichText: true));

Finder _textContaining(Finder card, Pattern pattern) =>
    _in(card, find.textContaining(pattern, findRichText: true));

/// The lifecycle node: the semantics wrapper the card puts around its status.
Finder _statusNode(Finder card) => _in(
  card,
  find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.identifier == TestIds.myWorkRoomStatus(_requestId),
  ),
);

/// Plain text of every paragraph under [node].
List<String> _texts(WidgetTester tester, Finder node) => [
  for (final text in tester.widgetList<RichText>(
    _in(node, find.byType(RichText)),
  ))
    text.text.toPlainText(),
];

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

/// The paragraph that renders the lifecycle.
Finder _statusText(Finder card) =>
    _in(_statusNode(card), find.byType(RichText)).first;

void _expectFullyShown(WidgetTester tester, Finder label) {
  expect(label, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(label);
  expect(paragraph.maxLines, isNot(1), reason: 'no forced single line');
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'not ellipsized');
}

void main() {
  setUpRequestsTitleTests();

  group('Requests lifecycle line is one short sentence-case phase', () {
    for (final (locale, looking, coordinating) in [
      (_en, 'Looking for helpers', 'Coordinating the plan'),
      (_ru, 'Ищем помощь', 'Согласование'),
    ]) {
      final lang = locale.languageCode;
      for (final (phase, label, admitted) in [
        ('looking for helpers', looking, false),
        ('coordinating', coordinating, true),
      ]) {
        testWidgets('$lang: a $phase Request reads exactly "$label"', (
          tester,
        ) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            _request(now: now, admitted: admitted),
            (card, l10n) {
              final status = _statusNode(card);
              expect(status, findsOneWidget);
              expect(_text(status, label), findsOneWidget);
              expect(_texts(tester, status), [label]);
              expect(_textContaining(card, label.toUpperCase()), findsNothing);
              for (final text in _texts(tester, status)) {
                expect(text, isNot(contains(' · ')));
              }
              expect(
                _rect(tester, _text(status, label)).bottom,
                lessThanOrEqualTo(_rect(tester, _text(card, _title)).top),
              );
            },
            now: now,
            locale: locale,
          );
        });
      }
    }

    for (final (locale, label) in [(_en, 'Open'), (_ru, 'Открыт')]) {
      testWidgets(
        '${locale.languageCode}: an open Request the viewer offered help on '
        'reads exactly "$label"',
        (tester) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            _request(now: now, own: false),
            (card, l10n) {
              final status = _statusNode(card);
              expect(status, findsOneWidget);
              expect(_texts(tester, status), [label]);
              expect(_textContaining(card, label.toUpperCase()), findsNothing);
              expect(
                _rect(tester, _text(status, label)).bottom,
                lessThanOrEqualTo(_rect(tester, _text(card, _title)).top),
              );
            },
            now: now,
            locale: locale,
            helping: true,
          );
        },
      );
    }
  });

  group('No offers yet sits below the title, not in the lifecycle', () {
    for (final (locale, copy) in [
      (_en, 'No offers yet'),
      (_ru, 'Пока нет предложений'),
    ]) {
      testWidgets('${locale.languageCode}: zero offers shows "$copy" once', (
        tester,
      ) async {
        final now = DateTime.now();
        await _withCard(
          tester,
          _request(now: now),
          (card, l10n) {
            final context = _text(card, copy);
            expect(context, findsOneWidget);
            expect(_in(_statusNode(card), find.text(copy)), findsNothing);
            expect(
              _textContaining(
                _statusNode(card),
                RegExp('no offers|нет предложений', caseSensitive: false),
              ),
              findsNothing,
            );
            expect(
              _rect(tester, context).top,
              greaterThan(_rect(tester, _text(card, _title)).bottom),
            );
          },
          now: now,
          locale: locale,
        );
      });
    }

    test('"No offers yet" has one EN entry translated to '
        '"Пока нет предложений" in RU', () {
      Map<String, Object?> arb(String path) =>
          (jsonDecode(File(path).readAsStringSync()) as Map)
              .cast<String, Object?>();
      final en = arb('l10n/app_en.arb');
      final ru = arb('l10n/app_ru.arb');
      final keys = [
        for (final MapEntry(:key, :value) in en.entries)
          if (!key.startsWith('@') && value == 'No offers yet') key,
      ];
      expect(keys, hasLength(1), reason: 'one app_en.arb entry');
      final key = keys.single;
      expect(ru[key], 'Пока нет предложений');
      // The flutter gen-l10n output carries the same copy as the ARB.
      final getter = RegExp('String get ${RegExp.escape(key)}\\b');
      expect(
        File('lib/ui/l10n/l10n.dart').readAsStringSync(),
        matches(getter),
      );
      for (final (file, copy) in [
        ('lib/ui/l10n/l10n_en.dart', 'No offers yet'),
        ('lib/ui/l10n/l10n_ru.dart', 'Пока нет предложений'),
      ]) {
        final source = File(file).readAsStringSync();
        final at = source.indexOf(getter);
        expect(at, isNonNegative, reason: '$key in $file');
        expect(
          source.substring(at, at + 200),
          contains("'$copy'"),
          reason: '$file returns the ARB copy',
        );
      }
    });

    testWidgets(
      'a pending offer drops "Пока нет предложений" and keeps the decision',
      (tester) async {
        final now = DateTime.now();
        await _withCard(
          tester,
          _request(now: now, offers: 1),
          (card, l10n) {
            expect(
              _textContaining(
                card,
                RegExp('нет предложений', caseSensitive: false),
              ),
              findsNothing,
            );
            final decision = _in(card, find.byType(MyWorkObligationBlock));
            expect(decision, findsOneWidget);
            // The pane names the offer and keeps its control.
            expect(_textContaining(decision, 'Offerer 0'), findsOneWidget);
            expect(_textContaining(decision, 'I can lend one'), findsOneWidget);
            final controls = [
              for (final label in [
                l10n.myWorkReviewOffer,
                l10n.myWorkObligationRespond,
              ])
                ..._in(
                  decision,
                  find.ancestor(
                    of: find.text(label),
                    matching: find.byWidgetPredicate(
                      (widget) => widget is ButtonStyleButton,
                    ),
                  ),
                ).evaluate(),
            ];
            expect(controls, isNotEmpty, reason: 'review/respond control');
            final control = controls.first.widget as ButtonStyleButton;
            expect(control.onPressed, isNotNull);
            expect(_texts(tester, _statusNode(card)), [
              l10n.beaconPhaseLookingForHelpers,
            ]);
          },
          now: now,
          locale: _ru,
          attention: _offerDecision(now),
        );
      },
    );
  });

  group('Inactivity is a below-title context, shown once per event', () {
    for (final locale in [_en, _ru]) {
      testWidgets(
        '${locale.languageCode}: a quiet Request with no preview keeps '
        'its inactivity once, below the title',
        (tester) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            _request(now: now, admitted: true, age: const Duration(days: 34)),
            (card, l10n) {
              final quiet = _textContaining(card, _quiet34);
              expect(quiet, findsOneWidget);
              expect(
                _textContaining(_statusNode(card), _quietAny),
                findsNothing,
              );
              expect(
                _rect(tester, quiet).top,
                greaterThan(_rect(tester, _text(card, _title)).bottom),
              );
            },
            now: now,
            locale: locale,
          );
        },
      );
    }

    testWidgets(
      'a 34-day-old file preview replaces the inactivity span',
      (tester) async {
        final now = DateTime.now();
        final at = now.subtract(const Duration(days: 34));
        await _withCard(
          tester,
          _request(now: now, admitted: true, age: const Duration(days: 34)),
          (card, l10n) {
            expect(
              _in(card, find.byType(MyWorkLatestMessageLine)),
              findsOneWidget,
            );
            final line = _in(card, find.byType(MyWorkLatestMessageLine));
            expect(
              _textContaining(line, l10n.myWorkLatestFile),
              findsOneWidget,
            );
            // The file line carries the age of the file itself.
            expect(
              _textContaining(
                line,
                relativeOrDate(when: at, now: now, l10n: l10n),
              ),
              findsOneWidget,
            );
            expect(_textContaining(card, _quietAny), findsNothing);
          },
          now: now,
          locale: _ru,
          roomHints: InboxRoomCardHints(
            isRoomMember: true,
            roomUnreadCount: 0,
            lastActivityAt: at,
            lastMessageAt: at,
            lastMessageKind: 'file',
            lastMessageAuthorId: _helperId,
            lastMessageAuthorName: 'Bob',
          ),
        );
      },
    );

    for (final locale in [_en, _ru]) {
      testWidgets(
        '${locale.languageCode}: a latest message that is the last activity '
        'event shows its age once',
        (tester) async {
          final now = DateTime.now();
          final at = now.subtract(const Duration(hours: 2));
          final request = _request(
            now: now,
            admitted: true,
            age: const Duration(hours: 2),
          );
          await _withCard(
            tester,
            request,
            (card, l10n) {
              final age = relativeOrDate(when: at, now: now, l10n: l10n);
              final token = RegExp(
                '(^|[^\\p{L}\\p{N}])${RegExp.escape(age)}(?![\\p{L}\\p{N}])',
                unicode: true,
              );
              final texts = _texts(tester, card);
              expect(
                texts.expand(token.allMatches).length,
                1,
                reason: 'age «$age» in ${texts.join(' | ')}',
              );
              // The one age sits on the preview of that event.
              expect(
                _textContaining(
                  _in(card, find.byType(MyWorkLatestMessageLine)),
                  age,
                ),
                findsOneWidget,
              );
              expect(_textContaining(card, _quietAny), findsNothing);
            },
            now: now,
            locale: locale,
            // One event: Bob pinned a fact; the room's latest message is
            // that fact, by the same actor at the same instant.
            lastEvent: {
              ..._planUpdateAtLastActivity(request),
              'id': 'fact-pinned-1',
              'type': BeaconActivityEventTypeBits.factPinned,
              'createdAt': _iso(at),
            },
            roomHints: InboxRoomCardHints(
              isRoomMember: true,
              roomUnreadCount: 0,
              lastActivityAt: at,
              lastMessageAt: at,
              lastMessageKind: 'fact',
              lastMessageAuthorId: _helperId,
              lastMessageAuthorName: 'Bob',
            ),
          );
        },
      );
    }
  });

  group('Requests header order and spacing', () {
    testWidgets(
      'The deadline follows the coordinating header and people',
      (tester) async {
        final now = DateTime(2026, 6, 1, 12);
        await _withCard(
          tester,
          {
            ..._request(now: now, admitted: true),
            'end_at': _iso(now.subtract(const Duration(days: 1))),
          },
          (card, l10n) {
            final phase = _statusNode(card);
            expect(_texts(tester, phase), ['Coordinating the plan']);
            final title = _rect(tester, _text(card, _title));
            final people = _rect(
              tester,
              _in(card, find.byType(BeaconInvolvedPeopleFacePile)),
            );
            expect(people.top, greaterThanOrEqualTo(title.bottom));
            final date = _rect(
              tester,
              _text(card, l10n.beaconCardScheduleOverdue),
            );
            final icon = _rect(
              tester,
              _in(card, find.byIcon(Icons.timer_outlined)),
            );
            final row = date.expandToInclude(icon);
            expect(row.top - people.bottom, inInclusiveRange(12, 16));
          },
          now: now,
          size: requestsDesktop,
        );
      },
    );

    for (final (name, size, locale) in [
      ('RU 375×667', kPhoneSurface, _ru),
      ('RU desktop', requestsDesktop, _ru),
      ('EN desktop', requestsDesktop, _en),
    ]) {
      testWidgets(
        '$name: lifecycle, title, context, then people',
        (tester) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            _request(now: now, admitted: true, age: const Duration(days: 34)),
            (card, l10n) {
              final status = _rect(tester, _statusText(card));
              final title = _rect(tester, _text(card, _title));
              final context = _rect(tester, _textContaining(card, _quiet34));
              final people = _in(
                card,
                find.byType(BeaconInvolvedPeopleFacePile),
              );
              expect(title.top, greaterThan(status.bottom - .01));
              expect(context.top, greaterThan(title.bottom));
              expect(
                _rect(tester, people).top,
                greaterThan(context.bottom - .01),
              );
              expect(tester.takeException(), isNull);
            },
            now: now,
            size: size,
            locale: locale,
          );
        },
      );
    }

    for (final (name, size, locale, copy) in [
      ('RU 375×667', kPhoneSurface, _ru, 'Пока нет предложений'),
      ('EN desktop', requestsDesktop, _en, 'No offers yet'),
    ]) {
      testWidgets(
        '$name: an unanswered Request reads lifecycle, title, no offers, '
        'then its actions',
        (tester) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            // An author who may forward: the card's action is Forward.
            _request(now: now, canForward: true),
            (card, l10n) {
              final status = _rect(tester, _statusText(card));
              final title = _rect(tester, _text(card, _title));
              final context = _rect(tester, _text(card, copy));
              expect(title.top, greaterThan(status.bottom - .01));
              expect(context.top, greaterThan(title.bottom));
              // The viewer's own Request shows no people line (own avatar is
              // hidden), so the next element is the footer action.
              expect(
                _in(card, find.byType(BeaconInvolvedPeopleFacePile)),
                findsNothing,
              );
              final forward = _in(
                card,
                find.text(l10n.labelForward, findRichText: true),
              );
              expect(forward, findsWidgets);
              expect(
                _rect(tester, forward.first).top,
                greaterThan(context.bottom),
              );
              expect(tester.takeException(), isNull);
            },
            now: now,
            size: size,
            locale: locale,
          );
        },
      );
    }

    for (final (name, admitted, age) in [
      ('no offers', false, const Duration(minutes: 15)),
      ('inactivity', true, const Duration(days: 34)),
    ]) {
      testWidgets(
        '$name: 4 px from lifecycle to title, 8 px from title to context',
        (tester) async {
          final now = DateTime.now();
          await _withCard(
            tester,
            _request(now: now, admitted: admitted, age: age),
            (card, l10n) {
              final status = _rect(tester, _statusText(card));
              final title = _rect(tester, _text(card, _title));
              final context = _rect(
                tester,
                admitted
                    ? _textContaining(card, _quiet34)
                    : _text(card, 'No offers yet'),
              );
              expect(title.top - status.bottom, closeTo(4, .5));
              expect(context.top - title.bottom, closeTo(8, .5));
            },
            now: now,
          );
        },
      );
    }
  });

  group('Recomposed header keeps other cues', () {
    testWidgets(
      'the unread count stands before the menu, not in the message line',
      (
        tester,
      ) async {
        final now = DateTime.now();
        final at = now.subtract(const Duration(hours: 2));
        await _withCard(
          tester,
          _request(now: now, admitted: true),
          (card, l10n) {
            final line = _in(card, find.byType(MyWorkLatestMessageLine));
            expect(line, findsOneWidget);
            expect(_textContaining(line, 'Parking sorted?'), findsOneWidget);
            final count = l10n.myWorkUnreadCount(3);
            expect(_textContaining(line, count), findsNothing);
            final countRect = _rect(tester, _text(card, count));
            final menu = _rect(
              tester,
              _in(card, find.byType(BeaconOverflowMenu)),
            );
            expect(countRect.right, lessThanOrEqualTo(menu.left));
            expect(
              countRect.bottom,
              lessThanOrEqualTo(_rect(tester, _text(card, _title)).top),
            );
            // Under the recomposed header: the short lifecycle, then the title.
            expect(_texts(tester, _statusNode(card)), ['Согласование']);
            expect(
              _rect(tester, _textContaining(line, 'Parking sorted?')).top,
              greaterThan(_rect(tester, _text(card, _title)).bottom),
            );
          },
          now: now,
          locale: _ru,
          roomHints: InboxRoomCardHints(
            isRoomMember: true,
            roomUnreadCount: 3,
            lastActivityAt: at,
            lastMessageAt: at,
            lastMessageText: 'Parking sorted?',
            lastMessageAuthorId: _helperId,
            lastMessageAuthorName: 'Bob',
          ),
        );
      },
    );

    testWidgets(
      'a pinned fact keeps its own date beside the later latest-message age',
      (tester) async {
        final now = DateTime.now();
        final at = now.subtract(const Duration(hours: 2));
        final pinnedAt = now.subtract(const Duration(days: 3));
        final request = _request(
          now: now,
          admitted: true,
          age: const Duration(hours: 2),
        );
        await _withCard(
          tester,
          request,
          (card, l10n) {
            expect(_texts(tester, _statusNode(card)), ['Согласование']);
            // The ⚑ row: the pinned fact and when it was pinned.
            expect(_textContaining(card, 'Забрать 12 января'), findsOneWidget);
            final pinnedAge = compactRelativeTimeAgo(
              when: pinnedAt,
              now: now,
              l10n: l10n,
            );
            expect(_textContaining(card, pinnedAge), findsOneWidget);
            // The latest message is a different, later event with its own age.
            final messageAge = relativeOrDate(when: at, now: now, l10n: l10n);
            expect(messageAge, isNot(pinnedAge));
            expect(
              _textContaining(
                _in(card, find.byType(MyWorkLatestMessageLine)),
                messageAge,
              ),
              findsOneWidget,
            );
          },
          now: now,
          locale: _ru,
          lastEvent: {
            ..._planUpdateAtLastActivity(request),
            'id': 'fact-pinned-1',
            'type': BeaconActivityEventTypeBits.factPinned,
            'createdAt': _iso(pinnedAt),
          },
          roomHints: InboxRoomCardHints(
            isRoomMember: true,
            roomUnreadCount: 0,
            currentLineSnippet: 'Забрать 12 января',
            lastActivityAt: at,
            lastMessageAt: at,
            lastMessageText: 'Лестница у подъезда',
            lastMessageAuthorId: _helperId,
            lastMessageAuthorName: 'Bob',
          ),
        );
      },
    );

    testWidgets(
      'schedule dates and the next-step row stay beside the inactivity span',
      (tester) async {
        final now = DateTime(2026, 6, 1, 12);
        final start = DateTime(2026, 6, 15, 12);
        final end = DateTime(2026, 6, 17, 12);
        await _withCard(
          tester,
          {
            ..._request(
              now: now,
              admitted: true,
              age: const Duration(days: 34),
            ),
            'start_at': _iso(start),
            'end_at': _iso(end),
          },
          (card, l10n) {
            final day = DateFormat.MMMd('ru');
            expect(
              _text(card, '${day.format(start)} – ${day.format(end)}'),
              findsOneWidget,
            );
            expect(_textContaining(card, 'Забрать 12 января'), findsOneWidget);
            final quiet = _textContaining(card, _quiet34);
            expect(quiet, findsOneWidget);
            expect(_texts(tester, _statusNode(card)), ['Согласование']);
            expect(
              _rect(tester, quiet).top,
              greaterThan(_rect(tester, _text(card, _title)).bottom),
            );
          },
          now: now,
          locale: _ru,
          roomHints: const InboxRoomCardHints(
            isRoomMember: true,
            roomUnreadCount: 0,
            currentLineSnippet: 'Забрать 12 января',
          ),
        );
      },
    );
  });

  group('Russian phone at 1.3× text shows the header in full', () {
    for (final (name, admitted, age, context) in [
      ('no offers', false, const Duration(minutes: 15), 'Пока нет предложений'),
      ('inactivity', true, const Duration(days: 34), null),
    ]) {
      testWidgets('$name: lifecycle and context are not clipped', (
        tester,
      ) async {
        final now = DateTime.now();
        await _withCard(
          tester,
          _request(now: now, admitted: admitted, age: age),
          (card, l10n) {
            _expectFullyShown(tester, _statusText(card));
            // The context is its own line under the title, not a suffix of
            // the lifecycle that the lifecycle line has to fit.
            expect(
              _textContaining(
                _statusNode(card),
                RegExp('нет предложений|нет активности', caseSensitive: false),
              ),
              findsNothing,
            );
            _expectFullyShown(
              tester,
              context == null
                  ? _textContaining(card, _quiet34)
                  : _text(card, context),
            );
            expect(tester.takeException(), isNull);
          },
          now: now,
          size: kPhoneSurface,
          locale: _ru,
          textScale: 1.3,
        );
      });
    }

    testWidgets('file preview: lifecycle and preview line are not clipped', (
      tester,
    ) async {
      final now = DateTime(2027, 1, 1, 12);
      final at = now.subtract(const Duration(days: 34));
      await _withCard(
        tester,
        _request(now: now, admitted: true, age: const Duration(days: 34)),
        (card, l10n) {
          _expectFullyShown(tester, _statusText(card));
          final line = _in(card, find.byType(MyWorkLatestMessageLine));
          expect(line, findsOneWidget);
          expect(_textContaining(line, '${at.year}'), findsOneWidget);
          _expectFullyShown(
            tester,
            _textContaining(line, l10n.myWorkLatestFile),
          );
          expect(tester.takeException(), isNull);
        },
        now: now,
        size: kPhoneSurface,
        locale: _ru,
        textScale: 1.3,
        roomHints: InboxRoomCardHints(
          isRoomMember: true,
          roomUnreadCount: 0,
          lastActivityAt: at,
          lastMessageAt: at,
          lastMessageKind: 'file',
          lastMessageAuthorId: _helperId,
          lastMessageAuthorName: 'Bob',
        ),
      );
    });
  });
}
