import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/bond_only_user_wire.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _candidate = 'Ucandidate001';
const _fieldOnly = 'map-only';
const _name = 'Clara';

class _UnusedBeacons extends Fake implements BeaconRepository {}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Finder _chip(String id) => find.byKey(Key('constellation.composer.chip.$id'));

/// Serves forwardCandidates over HTTP and runs it through RemoteApiService,
/// ForwardRepository, ForwardCase, ConstellationCubit.composerPeople and the
/// composer into the Field screen with its composer sheet.
Future<void> _withWireField(
  WidgetTester tester,
  Future<void> Function(
    ConstellationCubit field,
    ConstellationComposerCubit composer,
    Offset fieldOnlyAt,
  )
  check, {
  int status = 200,
  bool transportFails = false,
  Locale locale = const Locale('en'),
  Map<String, String> wireCandidates = const {_candidate: _name},
}) async {
  final sent = <WireSent>[];
  final candidates = {
    '__typename': 'query_root',
    'forwardCandidates': [
      for (final MapEntry(key: id, value: name) in wireCandidates.entries)
        ...(bondOnlyUserWire(id: id, name: name)['forwardCandidates']
            as List<Object?>),
    ],
  };
  await withRemoteWire(
    {'ForwardCandidatesFetch': candidates},
    sent,
    (remote) async {
      final realtime = buildTestRealtimeSync();
      final forward = ForwardRepository(
        remote,
        _UnusedBeacons(),
        realtime.port,
      );
      addTearDown(realtime.port.dispose);
      addTearDown(forward.dispose);
      final (:field, :composer) = await loadCandidateComposer(
        forward,
        skipForwardLoad: true,
        peers: [
          for (final id in wireCandidates.keys) ConstellationPerson(id: id),
          const ConstellationPerson(id: _fieldOnly),
        ],
        trusted: true,
      );
      await pumpComposerHarnessScreen(
        tester,
        cubit: field,
        composer: composer,
        locale: locale,
      );
      await tester.pumpAndSettle();
      // The normal Field draws the Field-only peer; remember where.
      expect(_node(_fieldOnly), findsOneWidget);
      final fieldOnlyAt = tester.getCenter(_node(_fieldOnly));
      composer.start(
        BeaconKind.post,
        field.graphController.viewportLocalToScene(const Offset(640, 400)),
      );
      await tester.pumpAndSettle();
      expect(
        sent.where((r) => r.operationName == 'ForwardCandidatesFetch'),
        isNotEmpty,
      );
      await check(field, composer, fieldOnlyAt);
    },
    responseFor: (request) async {
      if (transportFails && request.operationName == 'ForwardCandidatesFetch') {
        throw http.ClientException('connection reset');
      }
      return candidates;
    },
    sessionSubject: composerHarnessEgo.id,
    httpStatusFor: (r) =>
        r.operationName == 'ForwardCandidatesFetch' ? status : 200,
  );
}

void main() {
  group('verified composer candidates over the wire', () {
    testWidgets(
      'tapping the wire candidate on the map adds its named chip; a '
      'Field-only peer never gets one',
      (tester) async {
        await _withWireField(tester, (field, composer, fieldOnlyAt) async {
          expect(composer.state.eligible, {_candidate});
          // Start from an empty audience so every step below is fixed.
          composer.restoreRecipients(const {}, const {});
          await tester.tap(
            find.byKey(const Key('constellation.composer.add_person')),
          );
          await tester.pumpAndSettle();
          expect(composer.state.manualSelectionEnabled, isTrue);
          expect(composer.state.selected, isEmpty);
          expect(_chip(_candidate), findsNothing);

          expect(_node(_candidate), findsOneWidget);
          await tester.tap(_node(_candidate));
          await tester.pumpAndSettle();
          expect(composer.state.selected, {_candidate});
          expect(
            find.descendant(of: _chip(_candidate), matching: find.text(_name)),
            findsOneWidget,
          );

          // Where the Field drew the Field-only peer, and the map-tap and
          // restore intents for it: none may choose it.
          await tester.tapAt(fieldOnlyAt);
          await tester.pumpAndSettle();
          composer
            ..toggleMapRecipient(_fieldOnly)
            ..restoreRecipients({_candidate, _fieldOnly}, const {});
          await tester.pumpAndSettle();
          expect(_chip(_fieldOnly), findsNothing);
          expect(composer.state.selected, {_candidate});
          expect(composer.state.eligible, {_candidate});
        });
      },
    );

    testWidgets(
      'starting the composer with a wire candidate laid out on the Field '
      'addresses nobody until the viewer picks them',
      (tester) async {
        await _withWireField(tester, (field, composer, _) async {
          expect(composer.state.eligible, {_candidate});
          expect(_node(_candidate), findsOneWidget);
          await composer.contentChanged();
          await tester.pumpAndSettle();
          expect(composer.state.selected, isEmpty);
          expect(_chip(_candidate), findsNothing);
          expect(
            find.text(L10nEn().constellationComposerRecipients(0)),
            findsOneWidget,
          );

          expect(composer.forwardCubit, isNotNull);
          expect(composer.forwardCubit!.state.selectedIds, isEmpty);
          expect(composer.fullFormHandoff()!.recipientIds, isEmpty);
        });
      },
    );

    testWidgets(
      'starting the composer among three wire candidates laid out on the '
      'Field addresses none of them',
      (tester) async {
        const three = {
          'Ucandidate001': 'Clara',
          'Ucandidate002': 'Boris',
          'Ucandidate003': 'Dana',
        };
        await _withWireField(wireCandidates: three, tester, (
          field,
          composer,
          _,
        ) async {
          expect(composer.state.eligible, three.keys.toSet());
          await composer.contentChanged();
          await tester.pumpAndSettle();
          for (final id in three.keys) {
            expect(_node(id), findsOneWidget, reason: '$id is on the map');
            expect(_chip(id), findsNothing, reason: 'no chip for $id');
          }
          expect(composer.state.selected, isEmpty);
          expect(
            find.text(L10nEn().constellationComposerRecipients(0)),
            findsOneWidget,
          );

          expect(composer.forwardCubit!.state.selectedIds, isEmpty);
          expect(composer.fullFormHandoff()!.recipientIds, isEmpty);
        });
      },
    );

    for (final locale in const [Locale('en'), Locale('ru')]) {
      testWidgets(
        'HTTP 500 is a typed failure with retry and Create disabled in '
        '${locale.languageCode}',
        (tester) async {
          await _withWireField(
            tester,
            (field, composer, _) async {
              expectCandidateLoadFailure(tester, locale: locale);
              expectTypedCandidateFailure(composer);
              expect(composer.state.eligible, isEmpty);
              expect(composer.state.selected, isEmpty);
              expect(_chip(_fieldOnly), findsNothing);
            },
            status: 500,
            locale: locale,
          );
        },
      );
    }

    testWidgets(
      'a thrown transport error is the same typed failure with retry and '
      'Create disabled',
      (tester) async {
        await _withWireField(tester, (field, composer, _) async {
          expectCandidateLoadFailure(tester);
          expectTypedCandidateFailure(composer);
          expect(composer.state.eligible, isEmpty);
          composer
            ..toggleManualSelection()
            ..toggleMapRecipient(_fieldOnly);
          await tester.pump();
          expect(composer.state.selected, isEmpty);
          expect(_chip(_fieldOnly), findsNothing);
        }, transportFails: true);
      },
    );
  });
}
