import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../fixtures/field_viewer_session.dart';

const _joinedTitle = 'Нужны книги';
const _otherTitle = 'Нужны яблоки';

void main() {
  testWidgets(
    'Overview includes requests omitted by the graph participation filter',
    (
      tester,
    ) async {
      var servedParticipatedOnly = false;
      final session = FieldViewerSession(
        tester,
        overview: true,
        fieldResponseForVariables: (variables) {
          final participatedOnly = variables['participatedOnly'] == true;
          servedParticipatedOnly |= participatedOnly;
          return _fieldWire(participatedOnly: participatedOnly);
        },
      );
      await session.run(() async {
        Finder newsTitle(String title) => find.descendant(
          of: find.byType(DashboardNews),
          matching: find.text('Новый запрос · $title', findRichText: true),
        );

        // Establish that both rows are visible and eligible for the dashboard.
        expect(newsTitle(_joinedTitle).hitTestable(), findsOneWidget);
        expect(newsTitle(_otherTitle).hitTestable(), findsOneWidget);

        await tester.tap(
          find.byKey(TestIds.key(TestIds.constellationAppBarViewModeMap)),
        );
        await session.pump();
        await tester.tap(find.byKey(const Key('constellation.app_bar.more')));
        await session.pump();
        await tester.tap(
          find.byKey(const Key('constellation.app_bar.more.filters')),
        );
        await session.pump();

        final filter = find.byKey(
          TestIds.key(TestIds.constellationFilterParticipatedOnly),
        );
        expect(tester.widget<SwitchListTile>(filter).value, isFalse);
        await tester.ensureVisible(filter);
        await tester.tap(filter);
        await session.pump();
        expect(tester.widget<SwitchListTile>(filter).value, isTrue);
        expect(servedParticipatedOnly, isTrue);
        expect(session.field.state.isLoading, isFalse);
        expect(session.field.state.loadError, isNull);
        Navigator.of(tester.element(filter)).pop();
        await session.pump();

        await tester.tap(
          find.byKey(TestIds.key(TestIds.constellationAppBarViewModeOverview)),
        );
        await session.pump();
        expect(tester.takeException(), isNull);
        expect(newsTitle(_joinedTitle).hitTestable(), findsOneWidget);
        expect(
          newsTitle(_otherTitle).hitTestable(),
          findsOneWidget,
          reason:
              'Opening Overview must not require clearing the graph filter.',
        );
        expect(
          find.descendant(
            of: find.byType(DashboardNetwork),
            matching: find.text('Все 2'),
          ),
          findsOneWidget,
        );
        final agendaTitle = find.descendant(
          of: find.byType(DashboardCalendar),
          matching: find.text(_otherTitle),
        );
        await tester.ensureVisible(agendaTitle);
        await session.pump();
        expect(agendaTitle.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, compact: true);
    },
  );
}

Map<String, dynamic> _fieldWire({required bool participatedOnly}) {
  // The same instant as the FieldViewerSession clock, so both Requests are
  // on the selected calendar day in any host time zone.
  final today = DateTime.utc(2026, 12, 1);
  final response = constellationFieldWire(
    now: today,
    viewerId: 'a',
    contacts: const {'contact': 'Анна'},
    phantoms: const [],
  );
  Map<String, Object?> request(
    String id,
    String title, {
    required bool joined,
  }) => {
    '__typename': 'v2_ConstellationRequest',
    'id': id,
    'authorId': 'contact',
    'title': title,
    'status': 0,
    'startAt': today.toIso8601String(),
    'lastActivityAt': today.toIso8601String(),
    'hasCoordinates': false,
    'isMine': false,
    'viewerHasActiveHelpOffer': false,
    'viewerIsRoomParticipant': joined,
    'viewerHasForwardEdge': false,
    'helpOfferCount': 0,
    'coverSource': 0,
    'has_unread': false,
  };
  final field = response['constellationField'] as Map<String, dynamic>;
  field['requests'] = [
    request('req-joined', _joinedTitle, joined: true),
    if (!participatedOnly) request('req-other', _otherTitle, joined: false),
  ];
  return response;
}
