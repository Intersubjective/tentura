import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/features/constellation/data/repository/constellation_person_field_items_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_person_field_items_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/profile_view/data/repository/person_shared_context_repository.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/constellation_reference_fixture.dart';

void main() {
  setUpAll(loadBundledBodyFont);
  testWidgets(
    'opening a person reads only shared and authored work and opens off-map shared work in detail',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      final sent = <WireSent>[];
      const id = 'Boffmap000001';
      const title = 'Restore the orchard';
      await withRemoteWire(
        {
          'PersonSharedContexts': {
            '__typename': 'query_root',
            'personSharedContexts': [
              {
                '__typename': 'v2_PersonSharedContext',
                'beaconId': id,
                'title': title,
              },
            ],
          },
          'PersonFieldItems': {
            '__typename': 'query_root',
            'personFieldItems': {
              '__typename': 'v2_PersonFieldItemsPage',
              'items': [
                {
                  '__typename': 'v2_PersonFieldItem',
                  'id': 'Bauthored0001',
                  'kind': 0,
                  'authorId': 'am',
                  'title': 'Carry chairs',
                  'rootExcerpt': '',
                  'status': 0,
                  'hidden': false,
                  'lastActivityAt': '2026-11-05T12:00:00Z',
                  'expiresAt': null,
                },
              ],
              'counts': {
                '__typename': 'v2_PersonFieldCounts',
                'active': 1,
                'closed': 0,
                'hidden': 0,
              },
              'nextCursor': null,
            },
          },
        },
        sent,
        (remote) async {
          GetIt.I.registerSingleton<PersonSharedContextPort>(
            PersonSharedContextRepository(remote),
          );
          addTearDown(() => GetIt.I.unregister<PersonSharedContextPort>());
          final cubit = ConstellationCubit(
            case_: constellationCaseForField(constellationReferenceField()),
            viewer: kRefEgo,
            personFieldItemsCase: ConstellationPersonFieldItemsCase(
              ConstellationPersonFieldItemsRepository(remote),
            ),
          );
          addTearDown(cubit.close);
          await cubit.stream.firstWhere((s) => s.status is StateIsSuccess);
          await pumpConstellationBody(
            tester,
            cubit,
            size: const Size(1280, 800),
            locale: const Locale('en'),
            disableAnimations: true,
          );
          expect(cubit.requestById(id), isNull);
          expect(cubit.postById(id), isNull);
          expect(sent, isEmpty);
          await tester.tap(
            find.byKey(TestIds.key(TestIds.graphNode('am'))).hitTestable(),
          );
          await tester.pumpAndSettle();
          expect(find.text('Carry chairs'), findsOneWidget);
          expect(
            sent.map((s) => s.operationName),
            unorderedEquals(['PersonSharedContexts', 'PersonFieldItems']),
          );
          expect(
            sent
                .singleWhere((s) => s.operationName == 'PersonSharedContexts')
                .variables['userId'],
            'am',
          );
          expect(
            sent
                .singleWhere((s) => s.operationName == 'PersonFieldItems')
                .variables['personId'],
            'am',
          );
          final panel = find.byKey(
            TestIds.key(TestIds.graphPersonContextPanel),
          );
          final shared = find.descendant(
            of: panel,
            matching: find.byKey(
              const Key('constellation.person_items.row.$id'),
            ),
          );
          expect(shared, findsOneWidget);
          expect(
            find.descendant(of: panel, matching: find.text(title)),
            findsOneWidget,
          );
          expect(
            tester.getBottomLeft(shared).dy,
            lessThan(tester.getTopLeft(find.text('Carry chairs')).dy),
          );
          await tester.ensureVisible(shared);
          await tester.pumpAndSettle();
          await tester.tap(shared.hitTestable());
          await tester.pumpAndSettle();
          expect(navigator.named('openBeacon').map((call) => call.args['id']), [
            id,
          ]);
          expect(
            find.byKey(const Key('constellation.request_preview')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('constellation.post_preview')),
            findsNothing,
          );
          expect(panel, findsOneWidget);
        },
      );
    },
  );
}
