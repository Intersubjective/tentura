import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_card_metadata_row.dart';
import 'package:tentura/ui/util/beacon_schedule_presenter.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_compact_metadata_strip.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../my_work/requests_title_test_support.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';

const _requestId = 'Brequest00001';
const _viewer = Profile(id: 'Uviewer000001', displayName: 'Омар');
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

Map<String, dynamic> _closedRequest() => {
  '__typename': 'beacon',
  'id': _requestId,
  'title': 'Принести лестницу',
  'description': '',
  'needs': '',
  'tags': '',
  'created_at': '2026-06-01T12:00:00Z',
  'updated_at': '2026-06-15T12:00:00Z',
  'end_at': '2026-06-14T21:00:00Z',
  'deadline_date': '2026-06-15',
  'status': BeaconStatus.closed.smallintValue,
  'kind': 0,
  'forward_policy': 1,
  'cover_source': 0,
  'viewer_can_forward': false,
  'is_discoverable': true,
  'author': {
    '__typename': 'user',
    'id': 'Ualice',
    'display_name': 'Алиса',
    'description': '',
  },
  'beacon_images': <Object>[],
  'post_draft_attachments': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'admitted_helpers': <Object>[],
  'help_offers_aggregate': _emptyOffers,
  'unanswered_help_offers': _emptyOffers,
  'admitted_helpers_aggregate': _emptyOffers,
};

Future<Beacon?> _loadRequest(
  WidgetTester tester,
  Map<String, dynamic> response,
) async {
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  const loadTimeout = Duration(seconds: 10);

  return tester.runAsync<Beacon?>(() async {
    late BeaconViewState loaded;
    await withRemoteWire(
      {
        'BeaconFetchById': {
          '__typename': 'query_root',
          'beacon_by_pk': response,
        },
      },
      <WireSent>[],
      (remote) async {
        final repository = BeaconRepository(remote, realtime.port);
        final cubit = BeaconViewCubit(
          id: _requestId,
          myProfile: _viewer,
          beaconViewCase: buildTestBeaconViewCase(
            beaconRepo: repository,
            realtimeSyncCase: realtime.case_,
          ),
          effects: FakeUiEffectPort(),
        );
        try {
          loaded = cubit.state.beaconContextLoaded
              ? cubit.state
              : await cubit.stream
                    .firstWhere((state) => state.beaconContextLoaded)
                    .timeout(loadTimeout);
        } finally {
          await cubit.close();
          await repository.dispose();
        }
      },
    ).timeout(loadTimeout);
    return loaded.beacon;
  });
}

void main() {
  group('Author deadline on Overview and Requests', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    testWidgets(
      'the shared deadline date appears in the status card without losing list logistics',
      (tester) async {
        const locale = Locale('en');
        final now = DateTime.utc(2026, DateTime.june);
        final pickedDay = DateTime.utc(2026, 6, 15);
        final beacon = (await _loadRequest(tester, {
          ..._closedRequest(),
          'status': BeaconStatus.open.smallintValue,
          'author': {
            '__typename': 'user',
            'id': _viewer.id,
            'display_name': _viewer.displayName,
            'description': '',
          },
        }))!;
        expect(beacon.deadlineDate, pickedDay);
        expect(beacon.author.id, _viewer.id);
        await withClock(Clock.fixed(now), () async {
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: MyWorkCardMetadataRow(
                  beacon: beacon,
                  currentUserId: _viewer.id,
                  viewModel: MyWorkCardViewModel(
                    beaconId: beacon.id,
                    role: MyWorkCardRole.authored,
                    kind: MyWorkCardKind.authoredActive,
                    beacon: beacon,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final schedule = beaconSchedulePresentation(
            beacon: beacon,
            l10n: lookupL10n(locale),
            now: now,
          )!;
          expect(
            find.descendant(
              of: find.byType(MyWorkCardMetadataRow),
              matching: find.text(schedule.visibleText),
            ),
            findsOneWidget,
          );
          final harness = await pumpBeaconViewHarness(
            tester,
            size: kBeaconViewHarnessCompact,
            beaconState: beaconViewHarnessAuthorState(
              beaconId: beacon.id,
              authorId: _viewer.id,
            ).copyWith(beacon: beacon, myProfile: _viewer),
            threadsState: beaconViewHarnessThreadsState(authorId: _viewer.id),
          );
          addTearDown(harness.beaconViewCubit.close);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final shortDate = formatScheduleDeadlineDate(
            beacon.endAt!,
            deadlineDate: pickedDay,
            localeName: 'en',
            now: now,
          );
          final statusCard = find.ancestor(
            of: find.byIcon(Icons.send_outlined),
            matching: find.byType(TenturaTechCard),
          );
          expect(
            find.descendant(
              of: statusCard,
              matching: find.textContaining(shortDate),
            ),
            findsOneWidget,
          );
        });
      },
    );
  });

  group('Schedule edits on the Requests list', () {
    setUpRequestsTitleTests();
    testWidgets(
      'The picked deadline replaces both event dates and aligns with the next step',
      (tester) async {
        final now = DateTime(2026, 6, 1, 12);
        // A Request has either an event window or a deadline, never both
        // (beacon_deadline_date_shape_ck). Render both edits of the same ID.
        final request = {
          ..._closedRequest(),
          'status': BeaconStatus.open.smallintValue,
          'author': {
            '__typename': 'user',
            'id': _viewer.id,
            'display_name': _viewer.displayName,
            'description': '',
          },
        };
        final event = (await _loadRequest(tester, {
          ...request,
          'start_at': DateTime(2026, 6, 10, 12).toUtc().toIso8601String(),
          'end_at': DateTime(2026, 6, 12, 12).toUtc().toIso8601String(),
          'deadline_date': null,
        }))!;
        final deadline = (await _loadRequest(tester, request))!;
        expect(event.id, _requestId);
        expect(deadline.id, event.id);
        expect(deadline.deadlineDate, DateTime.utc(2026, 6, 15));
        const step = 'Bring ladder';
        await withClock(Clock.fixed(now), () async {
          final range = find.text('Jun 10 – Jun 12');
          final picked = find.text('by Jun 15');
          final before = await mountAuthoredRequest(
            tester,
            event,
            currentLine: step,
          );
          expect(descendantOf(before, range), findsOneWidget);
          expect(descendantOf(before, picked), findsNothing);
          expect(
            descendantOf(before, find.textContaining(step)),
            findsOneWidget,
          );
          final after = await mountAuthoredRequest(
            tester,
            deadline,
            currentLine: step,
          );
          expect(descendantOf(after, range), findsNothing);
          expect(descendantOf(after, picked), findsOneWidget);
          expect(
            tester.getTopLeft(descendantOf(after, picked)).dx,
            closeTo(
              tester
                  .getTopLeft(descendantOf(after, find.textContaining(step)))
                  .dx,
              .5,
            ),
          );
        });
      },
    );
  });

  group('Request schedule display', () {
    for (final example in requestScheduleCases) {
      testWidgets('compact metadata: ${example.name}', (tester) async {
        final beacon = await _loadRequest(tester, {
          ..._closedRequest(),
          'title': 'Borrow a ladder',
          ...example.wireFields,
        });
        expect(beacon?.title, 'Borrow a ladder');
        expect(beacon?.deadlineDate, example.deadlineDate);

        await withClock(Clock.fixed(example.now), () async {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: TenturaResponsiveScope(
                child: Scaffold(
                  body: BeaconCompactMetadataStrip(
                    beacon: beacon!,
                    involvedProfiles: const [],
                    currentUserId: _viewer.id,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        });

        final label = find.text(example.schedule);
        expect(label, findsOneWidget);
        if (example.quiet) {
          expect(find.text('Deadline passed'), findsNothing);
          expect(find.textContaining('due in'), findsNothing);
          final context = tester.element(label);
          expect(
            tester.widget<Text>(label).style?.color,
            isNot(
              isIn([
                Theme.of(context).colorScheme.error,
                context.tt.danger,
                context.tt.warn,
              ]),
            ),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final withPlace in [false, true]) {
    final variant = withPlace ? ' with location at large text' : '';
    testWidgets(
      'compact Russian card shows the full picked day after closing$variant',
      (tester) async {
        await usePhoneSurface(tester);
        if (withPlace) {
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final beacon = await _loadRequest(tester, {
          ..._closedRequest(),
          if (withPlace) ...{
            'lat': 52.52,
            'long': 13.4,
            'address_label': 'Берлин',
          },
        });

        final pickedDay = DateTime.utc(2026, 6, 15);
        expect(beacon?.id, _requestId);
        expect(beacon?.deadlineDate, pickedDay);

        // A previous-year deadline includes the year even on a narrow phone.
        await withClock(Clock.fixed(DateTime(2027)), () async {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('ru'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: TenturaResponsiveScope(
                child: Scaffold(
                  body: BeaconCompactMetadataStrip(
                    beacon: beacon!,
                    involvedProfiles: const [],
                    currentUserId: _viewer.id,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        });
        expect(tester.takeException(), isNull);

        final format = DateFormat.yMMMd('ru');
        final strip = find.byType(BeaconCompactMetadataStrip);
        final visibleText = tester.widgetList<Text>(
          find.descendant(of: strip, matching: find.byType(Text)),
        );
        final pickedDayLabel = format.format(pickedDay);
        expect(visibleText.map((text) => text.data), contains(pickedDayLabel));
        final schedule = find.descendant(
          of: strip,
          matching: find.text(pickedDayLabel),
        );
        expect(schedule, findsOneWidget);
        if (withPlace) {
          final pin = find.byIcon(TenturaIcons.location);
          expect(pin, findsOneWidget);
          expect(
            tester.getRect(schedule).right,
            lessThan(tester.getRect(pin).left),
          );
        }
        expect(
          tester.renderObject<RenderParagraph>(schedule).didExceedMaxLines,
          isFalse,
        );
      },
    );
  }
}
