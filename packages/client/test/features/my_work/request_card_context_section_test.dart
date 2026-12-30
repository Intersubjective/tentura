// MyWorkInit supplies the deadline, InboxRoomContextBatch the flag, and
// MyWorkLastActivityEvent its attribution. Exercise all three Ferry mappers:
// the plan and an unrelated activity preview are not the NOW row.
// Sibling matrix:
// * Requests list, authored/open and help-offered/enough help: RU authored
//   table and admitted helper; EN desktop covers past and future deadlines.
//   Other list cases: event range, blocker, Final check and picked day
//   in the sibling suites. Detail/Activity/plan: N/A, not this list layout.
// * Invitee/outsider: N/A, neither owns nor helps on the fixture Request.
//   Closed/archived and Posts: N/A, not active Request cards.
// * Cold, fast load: all wire cases. Own action/remote change/reload and
//   slow first-load gate: N/A, measuring the settled list, not invalidation,
//   lifecycle or loading. The pin's actor is the viewer, not a local edit.
// * RU 375×667, EN 320×568, EN 1440×900: title-keyline checks. Other
//   context checks cover RU 1.3× and EN 1280×800. Mouse, touch and keyboard:
//   N/A, no new input behaviour or browser claims.
import 'dart:convert';
import 'dart:ui' show BoxHeightStyle;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart'
    show kBeaconHudRowGap;
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/attention_case_factory.dart' show buildAttentionCase;
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _id = 'Bstartup00001';
const _title = 'Челлендж: стартап за 15 минут';
// Keep the divider reference short: a tall first item pushes the test card
// outside the lazy SliverList cache at 1.3×.
const _baselineTitle = 'План';
const _baselineId = 'Bbaseline0001';
const _short = 'ооо';
// Within the room's 60-character wire limit, but wider than a phone row.
const _long = 'Собрать команду и подготовить презентацию для встречи';
const _desktop = Size(1280, 800);
final _now = DateTime(2026, 6, 1, 12);
final _pinned = _now.subtract(const Duration(minutes: 17));

String _iso(DateTime date) => date.toUtc().toIso8601String();

Map<String, Object?> _user(String id, String name) => {
  '__typename': 'user',
  'id': id,
  'display_name': name,
  'description': '',
  'scores': <Object>[],
};

Map<String, Object?> _count(String type, int count) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': count},
};

Map<String, Object?> _request({
  required bool helping,
  required DateTime? deadline,
  required String title,
}) {
  final viewer = _user(requestsTestViewerId, requestsTestViewerName);
  final helper = helping ? viewer : _user('Uhelper00001', 'Bob');
  return {
    '__typename': 'beacon',
    'id': _id,
    'title': title,
    'author': helping ? _user('Ualice000001', 'Alice') : viewer,
    'description': '',
    'needs': '',
    'tags': '',
    'status':
        (helping ? BeaconStatus.enoughHelp : BeaconStatus.open).smallintValue,
    'kind': 0,
    'forward_policy': 0,
    'cover_source': 0,
    'is_discoverable': true,
    'viewer_can_forward': false,
    'access_level':
        (helping ? BeaconAccessLevel.member : BeaconAccessLevel.author).value,
    'access_reasons':
        (helping ? BeaconAccessReason.admitted : BeaconAccessReason.author).bit,
    'created_at': _iso(_now.subtract(const Duration(days: 5))),
    'updated_at': _iso(_pinned),
    'status_changed_at': _iso(_now.subtract(const Duration(days: 3))),
    if (deadline != null) 'end_at': _iso(deadline),
    'beacon_images': <Object>[],
    'post_draft_attachments': <Object>[],
    'decision_admitted_helpers': [
      {'__typename': 'beacon_admitted_helper', 'user': helper},
    ],
    'admitted_helpers': [
      {'__typename': 'beacon_admitted_helper', 'user': helper},
    ],
    'admitted_helpers_aggregate': _count('beacon_admitted_helper', 1),
    'help_offers': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'help_offers_aggregate': _count('beacon_help_offer', 0),
    'unanswered_help_offers': _count('beacon_help_offer', 0),
  };
}

// The optional author receipt written by the deadline sweep (also used by
// QA's after_due phase). An overdue end_at alone does not produce this row.
Map<String, dynamic> _quietReminderAttention(DateTime deadline, String title) =>
    {
      '__typename': 'query_root',
      'myWorkAttention': [
        {
          '__typename': 'v2_MyWorkBeaconAttention',
          'beaconId': _id,
          'unseenCount': 1,
          'firstEntryAt': _iso(_pinned),
          'liveObligations': <Object>[],
          'latestUnseen': {
            '__typename': 'v2_AttentionReceipt',
            'id': 'quiet-reminder',
            'category': 'asksOfMe',
            'kind': 'staleRemind',
            'priority': 'normal',
            'title': 'Your request has gone quiet',
            'body': 'Close it, extend it or post an update.',
            'actionUrl': '/#/beacon/view/$_id?is_deep_link=true',
            'createdAt': _iso(_pinned),
            'collapsedCount': 1,
            'beaconId': _id,
            'destinationKind': 'beacon',
            'targetEntityId': _id,
            'presentationKey': 'request_stale',
            'presentationPayloadJson': jsonEncode({
              'eventType': 'requestStale',
              'beaconId': _id,
              'staleReason': 'deadlinePassed',
              'endAt': _iso(deadline),
            }),
            'requiresAction': false,
            'beaconTitle': title,
            'beaconKind': 0,
            'surface': 'myWork',
            'itemKind': 'receipt',
          },
        },
      ],
    };

Future<void> _withRequest(
  WidgetTester tester, {
  required String? flag,
  required DateTime? deadline,
  required void Function(Finder card, L10n l10n) check,
  bool helping = false,
  Size size = kPhoneSurface,
  Locale locale = const Locale('ru'),
  Brightness brightness = Brightness.light,
  bool quietReminder = false,
  bool pinWithoutNextStep = false,
  bool childOfBaseline = false,
  String title = _title,
  double scale = 1,
}) async {
  if (size == kPhoneSurface) {
    await usePhoneSurface(tester);
  } else {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }
  final request = _request(helping: helping, deadline: deadline, title: title);
  // Measure dividers against a fully populated sibling in the same list.
  final compareDividers = !quietReminder && (deadline == null || flag == null);
  final includeBaseline = compareDividers || childOfBaseline;
  final sent = <WireSent>[];
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  final oldClock = RelativeTimestampTicker.debugClock;
  RelativeTimestampTicker.debugClock = () => _now;
  addTearDown(() => RelativeTimestampTicker.debugClock = oldClock);
  await tester.runAsync(
    () => withRemoteWire(
      {
        'MyWorkInit': {
          '__typename': 'query_root',
          'authoredNonArchived': [
            if (!helping) request,
            if (includeBaseline)
              {
                ...request,
                'id': _baselineId,
                'title': _baselineTitle,
                'updated_at': _iso(_now.subtract(const Duration(hours: 2))),
                'end_at': _iso(_now.subtract(const Duration(days: 1))),
              },
          ],
          'helpOfferedNonArchived': [
            if (helping)
              {
                '__typename': 'beacon_help_offer',
                'updated_at': request['status_changed_at'],
                'message': 'I can help',
                'stake_state': 2,
                'coordination': {
                  '__typename': 'beacon_help_offer_coordination',
                  'response_type': 0,
                  'updated_at': request['status_changed_at'],
                  'author_user_id': 'Ualice000001',
                  'author': request['author'],
                },
                'beacon': {...request, 'forward_edges': <Object>[]},
              },
          ],
          'obligationBeacons': <Object>[],
          'archivedIdHints': <Object>[],
        },
        'InboxRoomContextBatch': {
          '__typename': 'query_root',
          'InboxRoomContextBatch': [
            {
              '__typename': 'v2_InboxRoomContextRow',
              'beaconId': _id,
              'isRoomMember': true,
              'roomUnreadCount': 0,
              'currentLine': flag,
              if (childOfBaseline) 'parentBeaconId': _baselineId,
              if (childOfBaseline) 'parentTitle': _baselineTitle,
            },
            if (includeBaseline)
              {
                '__typename': 'v2_InboxRoomContextRow',
                'beaconId': _baselineId,
                'isRoomMember': true,
                'roomUnreadCount': 0,
                'currentLine': 'Согласовать время',
              },
          ],
        },
        'MyWorkLastActivityEvent': {
          '__typename': 'query_root',
          'myWorkLastActivityEvent': [
            if (flag != null || pinWithoutNextStep)
              {
                '__typename': 'v2_MyWorkLastActivityEventRow',
                'beaconId': _id,
                'id': 'fact-pinned-1',
                'type': BeaconActivityEventTypeBits.factPinned,
                'actorId': requestsTestViewerId,
                'actorTitle': requestsTestViewerName,
                'createdAt': _iso(_pinned),
              },
          ],
        },
        if (quietReminder) ...{
          'AttentionLiveObligations': {
            '__typename': 'query_root',
            'liveObligationBeacons': <String>[],
          },
          'MyWorkAttention': _quietReminderAttention(deadline!, title),
        },
      },
      sent,
      (remote) async {
        final attention = quietReminder
            ? buildAttentionCase(
                repository: AttentionRepository(remote),
                realtimeSyncCase: realtime.case_,
              )
            : buildStubAttentionCase(realtimeSyncCase: realtime.case_);
        final desk = MyWorkCubit(
          userId: requestsTestViewerId,
          myWorkCase: buildTestMyWorkCase(
            repo: MyWorkRepository(remote),
            roomHints: BeaconRoomHintsRepository(remote),
            attentionCase: attention,
            realtimeSyncCase: realtime.case_,
          ),
        );
        try {
          final loaded = await desk.stream
              .firstWhere((s) => s.firstLoadDone || s.hasError)
              .timeout(const Duration(seconds: 8));
          expect(loaded.loadError, isNull);
          expect(
            sent.map((s) => s.operationName),
            containsAll([
              'MyWorkInit',
              'InboxRoomContextBatch',
              'MyWorkLastActivityEvent',
              if (quietReminder) 'MyWorkAttention',
            ]),
          );
          await withClock(Clock.fixed(_now), () async {
            await mountRequests(
              tester,
              desk,
              size: size,
              locale: locale,
              brightness: brightness,
              textScale: scale,
            );
            expect(find.byType(MyWorkScreen), findsOneWidget);
            // Footer actions keep their full labels, so at 1.3× one card can
            // push the other past the lazy list's cache: scroll each into
            // view from the top rather than relying on the cache.
            final list = find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first;
            Future<void> reveal(String title) async {
              tester.state<ScrollableState>(list).position.jumpTo(0);
              await tester.pump();
              await tester.scrollUntilVisible(
                find.text(title),
                120,
                scrollable: list,
              );
            }

            final baselineDividers = <Type, int>{};
            if (compareDividers) {
              await reveal(_baselineTitle);
              final baseline = _card(_baselineTitle);
              expect(baseline, findsOneWidget);
              for (final icon in [Icons.timer_outlined, Icons.flag_outlined]) {
                expect(
                  descendantOf(baseline, find.byIcon(icon)),
                  findsOneWidget,
                );
              }
              for (final type in [Divider, TenturaHairlineDivider]) {
                baselineDividers[type] = descendantOf(
                  baseline,
                  find.byType(type),
                ).evaluate().length;
              }
            }
            double? parentLeft;
            if (quietReminder && childOfBaseline) {
              await reveal(_baselineTitle);
              parentLeft = tester.getTopLeft(_card(_baselineTitle)).dx;
            }
            await reveal(title);
            final card = _card(title);
            expect(card, findsOneWidget);
            if (parentLeft != null) {
              expect(
                tester.getTopLeft(card).dx,
                greaterThan(parentLeft),
                reason: 'The child Request is nested in the list',
              );
            }
            _expectNoFlexOverflow(tester, card);
            for (final MapEntry(key: type, value: count)
                in baselineDividers.entries) {
              expect(
                descendantOf(card, find.byType(type)),
                findsNWidgets(count),
              );
            }
            check(card, L10n.of(tester.element(card))!);
            expect(tester.takeException(), isNull);
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
          await attention.dispose();
        }
      },
      useSeedAuth: kIsWeb,
    ),
  );
}

Finder _card(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(BeaconCardShell),
);

Finder _label(Finder card, String text) =>
    descendantOf(card, find.text(text, findRichText: true));

// Check actual main-axis extents, even for an unpainted flex that hasn't
// yet reported its overflow through FlutterError.
void _expectNoFlexOverflow(WidgetTester tester, Finder card) {
  expect(tester.takeException(), isNull);
  final flexes = tester.renderObjectList<RenderFlex>(
    descendantOf(card, find.bySubtype<Flex>()),
  );
  for (final flex in flexes) {
    final horizontal = flex.direction == Axis.horizontal;
    final extent = horizontal ? flex.size.width : flex.size.height;
    for (final child in flex.getChildrenAsList()) {
      final offset = (child.parentData! as FlexParentData).offset;
      final bounds = offset & child.size;
      expect(
        horizontal ? bounds.left : bounds.top,
        greaterThanOrEqualTo(-.01),
        reason: 'Child starts outside $flex',
      );
      expect(
        horizontal ? bounds.right : bounds.bottom,
        lessThanOrEqualTo(extent + .01),
        reason: 'Child ends outside $flex',
      );
    }
  }
}

// These labels are LTR. Select each non-space run in logical order and
// measure the first visible glyph box of each actual line. Max line height
// gives the same top for different styles in the attribution. In particular,
// leading whitespace must not stand in for the start of the painted words.
List<double> _paintedStarts(
  WidgetTester tester,
  Finder label, {
  bool wraps = false,
}) {
  expect(label, findsOneWidget);
  final p = tester.renderObject<RenderParagraph>(label);
  expect(p.didExceedMaxLines, isFalse, reason: '$label must be shown in full');
  final starts = <double>[];
  double? previousTop;
  for (final word in RegExp(r'\S+').allMatches(p.text.toPlainText())) {
    final boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
      boxHeightStyle: BoxHeightStyle.max,
    );
    expect(boxes, isNotEmpty, reason: 'Missing text: ${word[0]}');
    for (final box in boxes) {
      expect(box.right, lessThanOrEqualTo(p.size.width + .5));
      if (previousTop != box.top) {
        starts.add(p.localToGlobal(Offset(box.left, box.top)).dx);
        previousTop = box.top;
      }
    }
  }
  expect(starts.length, greaterThanOrEqualTo(wraps ? 2 : 1));
  return starts;
}

// The widget suite can pin token *values*, not distinguish an identical
// literal. Check added EdgeInsets/SizedBox literals in the production diff
// separately, against the task's base rather than the current main branch.
Matcher _groupGap(TenturaTokens tt) => allOf(
  inInclusiveRange(12, 16),
  anyOf(closeTo(tt.rowGap, .5), closeTo(TenturaSpacing.cardPadding, .5)),
);

// Find a common full-width layout box for the rows, excluding the enclosing
// card column (which contains the identity too). No private widget type or
// prescribed Row/Column implementation is needed.
void _expectSection(
  WidgetTester tester,
  List<Finder> contents,
  Rect rows,
  Rect inner,
  Rect identity,
  Rect people,
  Rect footer,
) {
  Rect? section;
  final ancestors = <Set<Element>>[];
  for (final item in contents.skip(1)) {
    final parents = <Element>{};
    tester.element(item).visitAncestorElements(parents.add);
    ancestors.add(parents);
  }
  tester.element(contents.first).visitAncestorElements((element) {
    if (element is! RenderObjectElement) return true;
    final box = element.renderObject;
    if (box is! RenderBox) return true;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    if (bounds.top < people.bottom) return false;
    if (bounds.top <= rows.top + .5 &&
        bounds.bottom >= rows.bottom - .5 &&
        bounds.bottom <= footer.top + .5 &&
        (bounds.left - inner.left).abs() <= .5 &&
        (bounds.right - inner.right).abs() <= .5 &&
        ancestors.every((parents) => parents.contains(element))) {
      section = bounds;
      return false;
    }
    return true;
  });
  expect(
    section,
    isNotNull,
    reason: 'One full-width section for $rows between $people and $footer',
  );
  final bounds = section!;
  expect(bounds.top, greaterThanOrEqualTo(identity.bottom));
  final gap = _groupGap(tester.element(contents.first).tt);
  // HUD rows keep [topGap] inside the section; the painted icons sit one gap
  // below the identity block (checked in [_expectContext]).
  expect(bounds.top - people.bottom, inInclusiveRange(12, 16));
  expect(footer.top - bounds.bottom, gap);
}

void _expectContext(
  WidgetTester tester,
  Finder card,
  L10n l10n, {
  required String? schedule,
  required String? flag,
  bool overdue = true,
}) {
  final step = flag == null ? null : l10n.myWorkNextStep(flag);
  final shell = tester.widget<BeaconCardShell>(card);
  final body = tester.getRect(find.byWidget(shell.child));
  expect(shell.footer, isNotNull, reason: 'Members keep the discussion action');
  final footer = find.byWidget(shell.footer!);
  final action = descendantOf(footer, find.text(l10n.myWorkOpenChat));
  expect(action, findsOneWidget);
  final button = find.ancestor(
    of: action,
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  expect(tester.widget<ButtonStyleButton>(button).enabled, isTrue);
  expect(_label(card, l10n.myWorkViewOffer), findsNothing);
  final identity = tester.getRect(
    descendantOf(card, find.byType(BeaconRequestPreviewIdentity)),
  );
  // A phone leaves the people of the viewer's own Request to the Request;
  // the identity block then ends the header.
  final pile = descendantOf(card, find.byType(BeaconInvolvedPeopleFacePile));
  final people = pile.evaluate().isEmpty ? null : tester.getRect(pile);
  final actions = tester.getRect(footer);
  final tt = tester.element(card).tt;
  // Derive the target edges from the card surface independently of both
  // the body's measured width and the identity's leading media slot.
  final inner = requestCardInset(tester, card);
  expect(body.left, closeTo(inner.left, .5));
  expect(body.right, closeTo(inner.right, .5));
  expect(identity.left, closeTo(inner.left, .5));
  expect(identity.width, closeTo(inner.width, .5));
  if (people != null) {
    expect(
      people.top,
      greaterThanOrEqualTo(tester.getBottomLeft(_label(card, _title)).dy),
    );
  }
  final header = people ?? identity;

  final timer = descendantOf(card, find.byIcon(Icons.timer_outlined));
  final pin = descendantOf(card, find.byIcon(Icons.flag_outlined));
  expect(timer, schedule == null ? findsNothing : findsOneWidget);
  expect(pin, step == null ? findsNothing : findsOneWidget);
  expect(_label(card, l10n.beaconHudNoCurrentLine), findsNothing);
  if (step != null) expect(_label(card, step), findsOneWidget);
  expect(
    _label(card, l10n.beaconCardScheduleOverdue),
    schedule != null && overdue ? findsOneWidget : findsNothing,
  );
  if (schedule == null && step == null) {
    expect(
      body.bottom,
      closeTo(header.bottom, .5),
      reason: 'No empty context occupies space after the face pile',
    );
    expect(actions.top - body.bottom, closeTo(tt.rowGap, .5));
    expect(
      actions.top - header.bottom,
      closeTo(tt.rowGap, .5),
      reason: 'Only the normal footer gap, no empty context spacer',
    );
    return;
  }

  final contents = <Finder>[];
  final starts = <String, List<double>>{};
  Rect row(Finder icon, Finder label) =>
      tester.getRect(icon).expandToInclude(tester.getRect(label));
  Rect? deadlineRow;
  if (schedule != null) {
    final date = _label(card, schedule);
    expect(date, findsOneWidget);
    final context = tester.element(date);
    expect(
      tester.renderObject<RenderParagraph>(date).text.style?.color,
      overdue ? Theme.of(context).colorScheme.error : context.tt.textMuted,
    );
    deadlineRow = row(timer, date);
    contents.addAll([timer, date]);
    starts[schedule] = _paintedStarts(tester, date);
  }
  Rect? flagRow;
  if (step != null) {
    final text = _label(card, step);
    final age = compactRelativeTimeAgo(when: _pinned, now: _now, l10n: l10n);
    final byline = _label(card, '${l10n.myWorkLastEventYou} · $age');
    contents.addAll([pin, text, byline]);
    starts['author/time'] = _paintedStarts(tester, byline);
    starts[step] = _paintedStarts(tester, text, wraps: step.endsWith(_long));
    final attribution = tester.getRect(byline);
    expect(
      attribution.top - tester.getBottomLeft(text).dy,
      inInclusiveRange(0, 8),
    );
    flagRow = row(pin, text).expandToInclude(attribution);
  }
  if (schedule != null && step != null) {
    expect(
      tester.getCenter(timer).dx,
      closeTo(tester.getCenter(pin).dx, .5),
      reason:
          'Deadline and next step share one icon axis; text starts: $starts',
    );
    expect(starts[schedule]!.first, closeTo(starts[step]!.first, .5));
  }
  final keyline = beaconRequestPreviewTextStart(tt);
  final textStart = inner.left + keyline + 20 + tt.iconTextGap;
  for (final label in starts.entries) {
    for (final (index, start) in label.value.indexed) {
      expect(
        start,
        closeTo(textStart, .5),
        reason: '${label.key}, painted line ${index + 1}',
      );
    }
  }
  for (final icon in [if (schedule != null) timer, if (step != null) pin]) {
    expect(tester.getSize(icon), const Size.square(20));
    expect(tester.getTopLeft(icon).dx, closeTo(inner.left + keyline, .5));
    expect(
      tester.getCenter(icon).dx,
      closeTo(inner.left + keyline + 10, .5),
    );
  }
  if (deadlineRow != null && flagRow != null) {
    final gap = flagRow.top - deadlineRow.bottom;
    expect(gap, inInclusiveRange(4, 8));
    expect(
      gap,
      anyOf(
        closeTo(TenturaSpacing.cardStatusToTitle, .5),
        closeTo(kBeaconHudRowGap, .5),
        closeTo(tt.iconTextGap, .5),
      ),
    );
  }
  final rows = deadlineRow == null
      ? flagRow!
      : flagRow == null
      ? deadlineRow
      : deadlineRow.expandToInclude(flagRow);
  expect(rows.top, greaterThan(identity.bottom));
  expect(rows.top - header.bottom, inInclusiveRange(12, 16));
  expect(
    rows.top - identity.bottom,
    _groupGap(tt),
    reason: 'One group gap, without spacing for an absent row',
  );
  expect(actions.top - rows.bottom, _groupGap(tt));
  _expectSection(
    tester,
    contents,
    rows,
    inner,
    identity,
    header,
    actions,
  );
}

void main() {
  setUpRequestsTitleTests();
  final past = _now.subtract(const Duration(days: 1));
  group('Quiet Request reminder follows the card title keyline', () {
    setUpAll(loadBundledBodyFont);
    // Load the settled Requests screen cold, like the reload-first report.
    // This is the author's optional reminder, not a helper decision or an
    // archived card. Browser reload and input handling are not under test.
    for (final size in [
      kNarrowPhoneSurface,
      kPhoneSurface,
      const Size(667, 375),
      const Size(768, 1024),
      requestsDesktop,
    ]) {
      for (final (locale, brightness) in [
        for (final locale in [const Locale('en'), const Locale('ru')])
          for (final brightness in Brightness.values) (locale, brightness),
      ]) {
        for (final child in [false, true]) {
          final kind = child ? 'child' : 'top-level';
          testWidgets(
            '$kind card at ${size.width.toInt()}×${size.height.toInt()} '
            '${locale.languageCode} ${brightness.name}, 1× text',
            (tester) async {
              final title = locale.languageCode == 'ru' ? 'Переезд' : 'Move';
              await _withRequest(
                tester,
                title: title,
                deadline: past,
                flag: null,
                quietReminder: true,
                childOfBaseline: child,
                size: size,
                locale: locale,
                brightness: brightness,
                check: (card, l10n) {
                  if (child) {
                    expect(
                      _label(card, l10n.myWorkPartOfParent(_baselineTitle)),
                      findsOneWidget,
                    );
                  }
                  final titleStart = _paintedStarts(
                    tester,
                    _label(card, title),
                  ).first;
                  final headline = _label(
                    card,
                    locale.languageCode == 'ru'
                        ? 'В вашем запросе стало тихо'
                        : 'Your request has gone quiet',
                  );
                  expect(headline, findsOneWidget);
                  final textStarts = size == kPhoneSurface
                      ? _paintedStarts(tester, headline)
                      : [tester.getTopLeft(headline).dx];
                  final bell = descendantOf(
                    card,
                    find.byIcon(TenturaIcons.updates),
                  );
                  expect(bell, findsOneWidget);
                  // The glyph can be centered in a wider lead slot. Measure
                  // the bell itself, not the invisible slot's left edge.
                  final bellSize =
                      tester.widget<Icon>(bell).size ??
                      IconTheme.of(tester.element(bell)).size!;
                  final bellCenter = tester.getCenter(bell).dx;
                  expect(
                    bellCenter - bellSize / 2,
                    closeTo(titleStart, .5),
                    reason:
                        'The reminder bell must start on this card’s title keyline',
                  );
                  expect(
                    textStarts,
                    everyElement(
                      greaterThanOrEqualTo(
                        bellCenter +
                            bellSize / 2 +
                            tester.element(card).tt.iconTextGap -
                            .5,
                      ),
                    ),
                    reason:
                        'The full reminder text follows the bell with normal icon spacing',
                  );
                },
              );
            },
          );
        }
      }
    }
  });
  group('Request context from the wire', () {
    for (final scale in [1.0, 1.3]) {
      for (final (name, deadline, flag) in [
        ('overdue and attributed next step', past, _short),
        ('overdue and fully wrapped next step', past, _long),
        ('deadline alone', past, null),
        ('next step alone', null, _short),
        ('no rows leaves one footer gap', null, null),
      ]) {
        testWidgets('RU 375×667 $scale× authored: $name', (tester) async {
          await _withRequest(
            tester,
            deadline: deadline,
            flag: flag,
            scale: scale,
            check: (card, l10n) => _expectContext(
              tester,
              card,
              l10n,
              schedule: deadline == null ? null : 'Срок прошёл',
              flag: flag,
            ),
          );
        });
      }
      testWidgets(
        'RU 375×667 $scale× admitted helper: aligned rows above the footer',
        (tester) async {
          await _withRequest(
            tester,
            helping: true,
            deadline: past,
            flag: _short,
            scale: scale,
            check: (card, l10n) => _expectContext(
              tester,
              card,
              l10n,
              schedule: 'Срок прошёл',
              flag: _short,
            ),
          );
        },
      );
    }
    testWidgets(
      'EN desktop: overdue and attributed next step use the full inner width',
      (tester) async {
        await _withRequest(
          tester,
          size: _desktop,
          locale: const Locale('en'),
          deadline: past,
          flag: _short,
          check: (card, l10n) => _expectContext(
            tester,
            card,
            l10n,
            schedule: 'Deadline passed',
            flag: _short,
          ),
        );
      },
    );
    testWidgets(
      'EN desktop: a muted future deadline aligns with the flag',
      (tester) async {
        await _withRequest(
          tester,
          size: _desktop,
          locale: const Locale('en'),
          deadline: DateTime(2026, 6, 15, 12),
          flag: _short,
          check: (card, l10n) {
            _expectContext(
              tester,
              card,
              l10n,
              schedule: 'by Jun 15',
              flag: _short,
              overdue: false,
            );
          },
        );
      },
    );
  });
  group('Request card context starts on the title keyline', () {
    setUpAll(loadBundledBodyFont);
    for (final (size, locale) in [
      (kNarrowPhoneSurface, const Locale('en')),
      (kPhoneSurface, const Locale('ru')),
      (requestsDesktop, const Locale('en')),
    ]) {
      testWidgets(
        'due, flag, pin attribution and parent link at '
        '${size.width.toInt()}×${size.height.toInt()} ${locale.languageCode}',
        (tester) async {
          final requestTitle = locale.languageCode == 'ru' ? 'Переезд' : 'Move';
          // The first painted title line defines the card's keyline.
          double titleStart(Finder card) =>
              _paintedStarts(tester, _label(card, requestTitle)).first;
          double iconStart(Finder card, IconData icon) {
            final lead = descendantOf(card, find.byIcon(icon));
            expect(lead, findsOneWidget);
            return tester.getTopLeft(lead).dx;
          }

          Finder attribution(Finder card, L10n l10n) {
            final age = compactRelativeTimeAgo(
              when: _pinned,
              now: _now,
              l10n: l10n,
            );
            return _label(card, '${l10n.myWorkLastEventYou} · $age');
          }

          await _withRequest(
            tester,
            flag: _short,
            deadline: _now.add(const Duration(minutes: 30)),
            size: size,
            locale: locale,
            title: requestTitle,
            check: (card, l10n) {
              final title = titleStart(card);
              _paintedStarts(
                tester,
                _label(
                  card,
                  l10n.beaconCardScheduleDueIn(
                    l10n.durationRemainingMinutes(30),
                  ),
                ),
              );
              _paintedStarts(tester, _label(card, l10n.myWorkNextStep(_short)));
              _paintedStarts(tester, attribution(card, l10n));
              expect(
                iconStart(card, Icons.timer_outlined),
                closeTo(title, .5),
                reason: 'The due row starts on its title keyline',
              );
              expect(
                iconStart(card, Icons.flag_outlined),
                closeTo(title, .5),
                reason: 'The next-step flag starts on its title keyline',
              );
            },
          );

          await _withRequest(
            tester,
            flag: null,
            deadline: past,
            size: size,
            locale: locale,
            title: requestTitle,
            pinWithoutNextStep: true,
            childOfBaseline: true,
            check: (card, l10n) {
              final title = titleStart(card);
              _paintedStarts(
                tester,
                _label(card, l10n.beaconCardScheduleOverdue),
              );
              expect(
                iconStart(card, Icons.timer_outlined),
                closeTo(title, .5),
                reason: 'The overdue row starts on the child title keyline',
              );
              expect(
                _paintedStarts(
                  tester,
                  _label(card, l10n.myWorkPartOfParent(_baselineTitle)),
                ).first,
                closeTo(title, .5),
                reason: 'Part of starts on the child title keyline',
              );

              // A pin event does not require the room to have a next step.
              // An icon, when present, leads the row. Otherwise the byline
              // itself must start at the title, not a full-width wrapper.
              final pin = descendantOf(
                card,
                find.byWidgetPredicate(
                  (widget) =>
                      widget is Icon &&
                      const [
                        Icons.flag_outlined,
                        Icons.push_pin_outlined,
                        Icons.push_pin,
                      ].contains(widget.icon),
                ),
              );
              final bylineStart = _paintedStarts(
                tester,
                attribution(card, l10n),
              ).first;
              if (pin.evaluate().isEmpty) {
                expect(
                  bylineStart,
                  closeTo(title, .5),
                  reason:
                      'The standalone pin byline starts on the child title keyline',
                );
              } else {
                expect(pin, findsOneWidget);
                expect(
                  tester.getTopLeft(pin).dx,
                  closeTo(title, .5),
                  reason:
                      'The standalone pin icon starts on the child title keyline',
                );
                expect(
                  bylineStart,
                  greaterThanOrEqualTo(title - .5),
                  reason: 'The byline must not extend left of the row lead',
                );
              }
            },
          );
        },
      );
    }
  });
}
