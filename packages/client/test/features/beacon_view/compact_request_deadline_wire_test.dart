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
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_compact_metadata_strip.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';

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

  testWidgets('compact Russian card shows the full picked day after closing', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final beacon = await _loadRequest(tester, _closedRequest());

    final pickedDay = DateTime.utc(2026, 6, 15);
    expect(beacon?.id, _requestId);
    expect(beacon?.deadlineDate, pickedDay);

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
    expect(tester.takeException(), isNull);

    final format = DateTime.now().year == pickedDay.year
        ? DateFormat.MMMd('ru')
        : DateFormat.yMMMd('ru');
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
    expect(
      tester.renderObject<RenderParagraph>(schedule).didExceedMaxLines,
      isFalse,
    );
  });
}
