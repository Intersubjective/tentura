import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';
import 'package:tentura/features/closure/ui/screen/closure_review_page.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'support/closure_transparency_harness.dart' show closureRequestId;

const _first = 'Uhelper000001';
const _second = 'Uhelper000002';
const _names = {_first: 'Анна', _second: 'Борис'};
const _offers = {
  _first: ['transport'],
  _second: ['repair', 'tools', 'manual_work'],
};
const _epoch = 1;

void main() {
  testWidgets(
    'Finish now closes once without confirming legacy tags for either helper',
    (tester) async {
      await usePhoneSurface(tester);
      if (!GetIt.I.isRegistered<Logger>()) {
        GetIt.I.registerSingleton<Logger>(Logger('Closure finish wire test'));
        addTearDown(() => GetIt.I.unregister<Logger>());
      }
      final sent = <WireSent>[];
      await withRemoteWire(
        const {},
        sent,
        responseFor: (request) async {
          switch (request.operationName) {
            case 'ClosureState':
              return _review;
            case 'BeaconCloseNow':
              expect(
                request.variables,
                containsPair('beaconId', closureRequestId),
              );
              expect(request.variables, containsPair('expectedEpoch', _epoch));
              return {'beaconCloseNow': true};
            default:
              throw StateError(
                'Unexpected operation: ${request.operationName}',
              );
          }
        },
        (remote) async {
          final cubit = ClosureAuthorCubit(
            ClosureCase(ClosureRepository(remote)),
            beaconId: closureRequestId,
          );
          addTearDown(cubit.close);
          final navigator = GlobalKey<NavigatorState>();
          const requestTitle = 'Починить кран';
          await tester.pumpPeopleTagsWidget(
            MaterialApp(
              navigatorKey: navigator,
              locale: const Locale('ru'),
              supportedLocales: L10n.supportedLocales,
              localizationsDelegates: L10n.localizationsDelegates,
              theme: TenturaTheme.light(),
              home: const Scaffold(body: Text(requestTitle)),
            ),
          );
          navigator.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => ClosureReviewPage(
                beaconId: closureRequestId,
                role: ClosureRole.author,
                viewerId: 'Uauthor000001',
                author: const ClosureMember(
                  id: 'Uauthor000001',
                  displayName: 'Алекс',
                ),
                authorCubit: cubit,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final finish = find.text('Завершить сейчас');
          await tester.scrollUntilVisible(
            finish,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(finish.hitTestable(), findsOneWidget);
          await tester.tap(finish);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final operations = sent.map((r) => r.operationName);
          expect(
            operations.where((name) => name == 'BeaconCloseNow'),
            hasLength(1),
          );
          expect(operations, isNot(contains('ClosureSaveAcknowledgements')));
          expect(find.text(requestTitle), findsOneWidget);
          expect(finish, findsNothing);
        },
      );
    },
  );
}

final _review = {
  '__typename': 'query_root',
  'closureState': {
    '__typename': 'ClosureState',
    'epoch': _epoch,
    'status': 0,
    'role': 'author',
    'members': [
      for (final MapEntry(key: id, value: name) in _names.entries)
        {
          '__typename': 'ClosureMember',
          'id': id,
          'displayName': name,
          'helpTypes': _offers[id],
          'notInRequest': false,
        },
    ],
    'outcomes': [
      for (final id in _names.keys)
        {
          '__typename': 'ClosureOutcomeEntry',
          'helperId': id,
          'outcome': 'done',
        },
    ],
    'myMarks': <String>[],
    'closesAt': '2030-01-10T12:00:00Z',
    'canCloseNow': true,
    'canReopen': true,
    'extensionsUsed': 0,
  },
};
