import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/attention_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';

import '../../data/service/remote_api_client/retry_later_wire_support.dart';
import '../../support/attention_case_factory.dart';
import 'my_work_test_support.dart' show buildTestMyWorkCase;
import 'requests_title_test_support.dart';

String? _summary(WidgetTester tester) {
  final subtitle = tester.widget<TenturaPageTitle>(requestsPageTitle).subtitle;
  if (subtitle != null && subtitle.isNotEmpty) {
    expect(
      descendantOf(requestsPageTitle, find.text(subtitle)),
      findsOneWidget,
    );
  }
  return subtitle;
}

Map<String, Object?> _aggregate(String type) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': 0},
};

Map<String, Object?> _wireRequest(String id, BeaconStatus status) => {
  '__typename': 'beacon',
  'id': id,
  'title': 'Garden project $id',
  'description': '',
  'needs': '',
  'tags': '',
  'status': status.smallintValue,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'created_at': '2026-09-27T12:00:00Z',
  'updated_at': '2026-09-27T12:00:00Z',
  'status_changed_at': '2026-09-01T12:00:00Z',
  'beacon_images': [],
  'decision_admitted_helpers': <Object>[],
  'help_offers': [],
  'active_help_offers': [],
  'participant_help_offers': [],
  'admitted_helpers': [],
  'help_offers_aggregate': _aggregate('beacon_help_offer'),
  'unanswered_help_offers_aggregate': _aggregate('beacon_help_offer'),
  'admitted_helpers_aggregate': _aggregate('beacon_admitted_helper'),
  'author': {
    '__typename': 'user',
    'id': requestsTestViewerId,
    'display_name': 'Desk owner',
    'description': '',
    'scores': <Object>[],
  },
};

Map<String, Object?> _wireObligation(int index) => {
  '__typename': 'v2_AttentionReceipt',
  'id': 'review-receipt-$index',
  'category': 'asksOfMe',
  'kind': 'needsMe',
  'priority': 'normal',
  'title': 'Review needed',
  'body': 'Please review',
  'actionUrl': '/#/',
  'createdAt': '2026-09-10T12:00:00Z',
  'collapsedCount': 1,
  'beaconId': 'review',
  'presentationPayloadJson': '{}',
  'requiresAction': true,
  'surface': 'myWork',
  'itemKind': 'receipt',
};

void main() {
  setUpRequestsTitleTests();

  testWidgets(
    'transport requests produce the desk summary and a neutral Drafts count',
    (tester) async {
      await tester.runAsync(() async {
        final wire = stubServer(
          (call, _) => jsonResponse({
            'data': {
              '__typename': 'query_root',
              ...switch (call.operation) {
                'AttentionLiveObligations' => {
                  'liveObligationBeacons': ['review'],
                },
                'MyWorkInit' => {
                  'authoredNonArchived': [
                    for (final id in ['open-1', 'open-2'])
                      _wireRequest(id, BeaconStatus.open),
                    for (final id in ['draft-1', 'draft-2', 'draft-3'])
                      _wireRequest(id, BeaconStatus.draft),
                  ],
                  'helpOfferedNonArchived': <Object>[],
                  // This Request is only discoverable via the obligation IDs.
                  'obligationBeacons': [
                    if ((call.vars['obligationBeaconIds'] as List<Object?>)
                        .contains('review'))
                      {
                        ..._wireRequest('review', BeaconStatus.open),
                        'beacon_archiveds': <Object>[],
                      },
                  ],
                  'archivedIdHints': <Object>[],
                },
                'MyWorkAttention' => {
                  'myWorkAttention': [
                    if ((call.vars['beaconIds'] as List<Object?>).contains(
                      'review',
                    ))
                      {
                        '__typename': 'v2_MyWorkBeaconAttention',
                        'beaconId': 'review',
                        'unseenCount': 0,
                        'needsYouAt': '2026-09-10T12:00:00Z',
                        'liveObligations': [
                          for (final n in [1, 2]) _wireObligation(n),
                        ],
                      },
                  ],
                },
                'MyWorkLastActivityEvent' => {
                  'myWorkLastActivityEvent': <Object>[],
                },
                _ => throw StateError(
                  'Unexpected desk operation ${call.operation}',
                ),
              },
            },
          }),
        );
        await withRemote(wire.client, (remote) async {
          final attention = buildAttentionCase(
            repository: AttentionRepository(remote),
          );
          final desk = MyWorkCubit(
            userId: requestsTestViewerId,
            myWorkCase: buildTestMyWorkCase(
              repo: MyWorkRepository(remote),
              attentionCase: attention,
            ),
          );
          try {
            final loaded = await desk.stream
                .firstWhere((state) => state.firstLoadDone || state.hasError)
                .timeout(const Duration(seconds: 8));
            expect(loaded.loadError, isNull);
            expect(loaded.draftCount, 3);
            expect(loaded.attentionLoaded, isTrue);
            expect(
              wire.calls.map((call) => call.operation),
              containsAllInOrder([
                'AttentionLiveObligations',
                'MyWorkInit',
                'MyWorkAttention',
              ]),
            );
            expect(
              loaded.attentionByBeacon['review']?.liveObligations,
              hasLength(2),
            );
            await mountRequests(tester, desk, size: requestsTablet);
            expect(find.text('Garden project review'), findsOneWidget);
            final badge = descendantOf(
              requestsChipRow,
              find.byType(TenturaCountBadge),
            );
            expect(
              (_summary(tester), badge.evaluate().length),
              ('1 needs you · 2 in progress', 1),
            );
            final drafts = find.ancestor(
              of: requestsChip('Drafts'),
              matching: find.byType(FilterChip),
            );
            expect(descendantOf(drafts, badge), findsOneWidget);
            expect(descendantOf(badge, find.text('3')), findsOneWidget);
            final context = tester.element(badge);
            final pill = tester.widget<DecoratedBox>(
              descendantOf(badge, find.byType(DecoratedBox)),
            );
            expect(
              (pill.decoration as BoxDecoration).color,
              context.tt.neutralCounter,
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await desk.close();
            await attention.dispose();
          }
        });
      });
    },
  );

  testWidgets(
    'summary omits the zero in-progress part and disappears for an empty selection',
    (tester) async {
      final desk = stubRequestsDesk(loadedRequests(needsYou: 1, finished: 3));
      await mountRequests(tester, desk, size: requestsTablet);
      final active = _summary(tester);
      desk.setFilter(MyWorkFilter.helpOffered);
      await tester.pumpAndSettle();
      final empty = _summary(tester);
      expect(active, '1 needs you · 3 finished');
      expect(empty, anyOf(isNull, isEmpty));
    },
  );

  testWidgets(
    'loading never shows a temporary zero summary before the desk arrives',
    (tester) async {
      final desk = stubRequestsDesk(const MyWorkState());
      await mountRequests(tester, desk, size: requestsTablet);
      expect(find.textContaining('Loading your requests…'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\b0\b')), findsNothing);
      desk.finishLoading(loadedRequests(inProgress: 2));
      await tester.pumpAndSettle();
      expect(find.text('2 in progress'), findsOneWidget);
    },
  );

  testWidgets(
    'Helping summary counts only the Requests the viewer is helping with',
    (tester) async {
      final desk = stubRequestsDesk(
        loadedRequests(
          inProgress: 2,
          helping: 1,
        ).copyWith(filter: MyWorkFilter.helpOffered),
      );
      await mountRequests(tester, desk, size: requestsTablet);
      final helping = _summary(tester);
      desk.setFilter(MyWorkFilter.active);
      await tester.pumpAndSettle();
      expect((helping, _summary(tester)), ('1 in progress', '3 in progress'));
    },
  );

  testWidgets(
    'Russian summary inflects all three parts for 1, 2, 5 and 21 Requests',
    (tester) async {
      final desk = stubRequestsDesk(
        loadedRequests(needsYou: 1, inProgress: 1, finished: 1),
      );
      await mountRequests(
        tester,
        desk,
        locale: const Locale('ru'),
        size: requestsTablet,
      );
      final forms = <int, List<String>>{};
      for (final count in [1, 2, 5, 21]) {
        desk.finishLoading(
          loadedRequests(needsYou: count, inProgress: count, finished: count),
        );
        await tester.pumpAndSettle();
        final summary = _summary(tester);
        expect(
          summary,
          isNotNull,
          reason: 'Missing Russian summary for count $count',
        );
        expect(find.text(summary!).hitTestable(), findsOneWidget);
        final parts = summary.split('·');
        expect(parts, hasLength(3));
        final number = RegExp('\\b$count\\b');
        for (final part in parts) {
          expect(part, contains(number));
          expect(part, contains(RegExp('[А-Яа-яЁё]')));
        }
        forms[count] = [
          for (final part in parts) part.replaceAll(number, '').trim(),
        ];
      }
      expect(forms[21], forms[1]);
      for (var i = 0; i < 3; i++) {
        expect({forms[1]![i], forms[2]![i], forms[5]![i]}, hasLength(3));
      }
    },
  );
}
