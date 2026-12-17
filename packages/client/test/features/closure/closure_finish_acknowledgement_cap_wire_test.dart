import 'dart:convert';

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
// Anna already acknowledged Boris for repair and two Request need tags.
const _peerTags = {
  _second: {'repair', 'pets', 'equipment'},
};
const _epoch = 1;

void main() {
  testWidgets(
    'Finish now saves the tag that still fits before closing the Request',
    (tester) async {
      await usePhoneSurface(tester);
      if (!GetIt.I.isRegistered<Logger>()) {
        GetIt.I.registerSingleton<Logger>(Logger('Closure finish wire test'));
        addTearDown(() => GetIt.I.unregister<Logger>());
      }
      final authorTags = <String, Set<String>>{};
      final rejectedHelpers = <String>[];
      Map<String, Set<String>>? tagsAtClose;
      await withRemoteWire(
        const {},
        <WireSent>[],
        errorFor: (request) {
          if (request.operationName != 'ClosureSaveAcknowledgements') {
            return null;
          }
          if (_acceptedSlugs(request) != null) return null;
          final id = request.variables['helperId'] as String;
          rejectedHelpers.add(id);
          return {
            ...wireCodeError(1004),
            'message': 'Too many distinct acknowledgement tags for this helper',
          };
        },
        responseFor: (request) async {
          switch (request.operationName) {
            case 'ClosureState':
              return _review;
            case 'HelpOffersWithCoordination':
              return {
                'helpOffersWithCoordination': [
                  for (final id in _offers.keys) _offer(id),
                ],
              };
            case 'ClosureSaveAcknowledgements':
              expect(
                request.variables,
                containsPair('beaconId', closureRequestId),
              );
              expect(request.variables, containsPair('expectedEpoch', _epoch));
              authorTags[request.variables['helperId'] as String] =
                  _acceptedSlugs(request) ??
                  (throw StateError('The fixture accepted an oversized write'));
              return {'closureSaveAcknowledgements': true};
            case 'BeaconCloseNow':
              expect(
                request.variables,
                containsPair('beaconId', closureRequestId),
              );
              expect(request.variables, containsPair('expectedEpoch', _epoch));
              tagsAtClose = Map.of(authorTags);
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
          expect(authorTags[_first], {'transport'});
          expect(
            authorTags[_second],
            {'repair'},
            reason:
                'Corroborating repair fits without adding a distinct tag. '
                'Acknowledgements rejected by the cap: $rejectedHelpers.',
          );
          expect(
            rejectedHelpers,
            isEmpty,
            reason: 'Finish now should avoid the cap rejection, not ignore it.',
          );
          expect(tagsAtClose, {
            _first: {'transport'},
            _second: {'repair'},
          });
          expect(find.text(requestTitle), findsOneWidget);
          expect(finish, findsNothing);
        },
      );
    },
  );
}

// Mirror the wire contract for the two fixture subjects: one has no peer
// selections and the other has no remaining slots for new tags.
Set<String>? _acceptedSlugs(WireSent request) {
  final others = _peerTags[request.variables['helperId']] ?? const <String>{};
  final requested = Set<String>.from(request.variables['slugs'] as List);
  if (others.union(requested).length <= 3) return requested;
  if (request.variables['fitTagLimit'] != true) return null;
  final shared = requested.intersection(others);
  return shared.isEmpty ? null : shared;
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

Map<String, dynamic> _offer(String id) => {
  '__typename': 'HelpOfferWithCoordinationRow',
  'beaconId': closureRequestId,
  'userId': id,
  'message': 'Могу помочь',
  'helpType': jsonEncode(_offers[id]),
  'status': 0,
  'offerKind': 0,
  'stakeState': 0,
  'isDirectAuthorForward': false,
  'createdAt': '2030-01-08T12:00:00Z',
  'updatedAt': '2030-01-08T12:00:00Z',
  'user': {
    '__typename': 'User',
    'id': id,
    'displayName': _names[id],
    'description': '',
    'is_mutual_friend': false,
    'trusts_viewer': false,
  },
};
