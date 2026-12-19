// The graph composer keeps one recipient selection built only from explicit
// intent (hand picks, tags, full-form changes; never where people sit next to
// the draft), creates the server draft lazily on the first content edit, and
// mirrors the selection into the embedded `ForwardCubit` after every intent.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/constellation_composer_screen_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_create/fake_beacon_ports.dart';

const _positions = <String, Offset>{
  'Ua': Offset(10, 0),
  'Ub': Offset(20, 0),
  'Uc': Offset(30, 0),
  'Ud': Offset(100, 0),
  'Ue': Offset(200, 0),
};

void main() {
  late FakeBeaconWritePort write;
  late FakeUiEffectPort effects;
  late ConstellationComposerCubit composer;
  late List<ForwardCubit> forwards;

  setUp(() {
    write = FakeBeaconWritePort();
    effects = FakeUiEffectPort();
    forwards = [];
    composer = ConstellationComposerCubit(
      positions: _positions,
      eligible: _positions.keys.toSet(),
      createCubitFactory: (kind) => BeaconCreateCubit(
        kind: kind,
        beaconCreateCase: buildBeaconCreateCase(beacons: write),
        effects: effects,
      ),
      forwardCubitFactory: (beaconId) {
        final cubit = ForwardCubit(
          beaconId: beaconId,
          embedded: true,
          effects: effects,
          debugSkipInitialLoad: true,
        );
        forwards.add(cubit);
        return cubit;
      },
    );
  });

  tearDown(() async {
    await composer.close();
    for (final f in forwards) {
      await f.close();
    }
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// First recipient/content edit: makes the server draft and the forward cubit.
  Future<ForwardCubit> touch() async {
    await composer.contentChanged();
    await settle();
    return composer.forwardCubit!;
  }

  group('verified composer candidates', () {
    for (final peer in const [
      ConstellationPerson(id: 'blocked', pinState: 'blockedByMe'),
      ConstellationPerson(
        id: 'contact-only',
        fieldMembership: ConstellationFieldMembership.contactOnly,
      ),
      ConstellationPerson(
        id: 'temporary',
        fieldMembership: ConstellationFieldMembership.temporary,
      ),
      ConstellationPerson(id: 'tombstone', pinState: 'tombstone'),
    ]) {
      test(
        '${peer.id} cannot join by manual tap or restore',
        () async {
          final field = await loadComposerHarnessCubit(
            ComposerHarnessRepository(
              () => ConstellationField(
                loadedAt: DateTime.utc(2026, 10, 9),
                context: '',
                peers: [peer],
              ),
            ),
            forward: ComposerHarnessForwardRepository(
              candidateIds: const ['verified'],
            ),
          );
          // Supply a drop point even for peers the composing scene would hide.
          // Eligibility comes only from the actual Field candidate loader.
          final session = buildComposerHarnessComposer(
            eligible: const {},
            peopleSnapshot: () async {
              final people = await field.composerPeople();
              return (
                positions: {peer.id: Offset.zero},
                eligible: people.eligible,
              );
            },
          )..start(BeaconKind.request, Offset.zero);
          await settle();
          expect(
            session.state.eligible,
            isNot(contains(peer.id)),
            reason: 'a Field peer absent from candidates is never eligible',
          );
          expect(session.state.eligible, {'verified'});
          expect(session.state.selected, isEmpty);
          session
            ..toggleManualSelection()
            ..toggleMapRecipient(peer.id);
          expect(session.state.selected, isEmpty, reason: 'manual tap');
          session.restoreRecipients({peer.id}, const {});
          expect(
            session.state.selected,
            isEmpty,
            reason: 'full form return',
          );
        },
      );
    }

    for (final ids in const [
      <String>[],
      ['ego'],
    ]) {
      testWidgets('a successful $ids response leaves no recipients or retry', (
        tester,
      ) async {
        final forward = ComposerHarnessForwardRepository(candidateIds: ids);
        final session = (await loadCandidateComposer(
          forward,
          peers: const [ConstellationPerson(id: 'field-peer')],
        )).composer..start(BeaconKind.post, Offset.zero);
        await pumpCandidateSheet(tester, session);
        await tester.pump();
        expectNoCandidateLoadFailure(tester);
        expect(composerCandidatesLoad(session), isA<ForwardCandidatesEmpty>());
        expect(session.state.eligible, isEmpty);
        expect(
          composerCreateButton(tester).onPressed,
          isNotNull,
          reason: 'an empty verified load is loaded, not pending',
        );
        session
          ..toggleManualSelection()
          ..toggleMapRecipient('field-peer');
        expect(session.state.selected, isEmpty);
      });
    }

    test(
      'a failed read is a typed error state, not a Field fallback',
      () async {
        final (:field, composer: session) = await loadCandidateComposer(
          ComposerHarnessForwardRepository(
            load: () async => throw Exception('network unavailable'),
          ),
          peers: const [ConstellationPerson(id: 'field-peer')],
        );
        expect(field.state.field?.peers.map((p) => p.id), ['field-peer']);
        session.start(BeaconKind.post, Offset.zero);
        await settle();
        expectTypedCandidateFailure(session);
        expect(session.state.eligible, isEmpty);
        session
          ..toggleManualSelection()
          ..toggleMapRecipient('field-peer');
        expect(session.state.selected, isEmpty);
      },
    );

    test(
      'an unresolved read is typed as loading and offers no Field peer',
      () async {
        final pending = Completer<Iterable<Profile>>();
        final session = (await loadCandidateComposer(
          ComposerHarnessForwardRepository(load: () => pending.future),
          peers: const [ConstellationPerson(id: 'field-peer')],
        )).composer..start(BeaconKind.post, Offset.zero);
        await settle();
        expect(
          composerCandidatesLoad(session),
          isA<ForwardCandidatesLoading>(),
        );
        expect(session.state.eligible, isNot(contains('field-peer')));
        expect(session.state.eligible, isEmpty);
        pending.complete(const [Profile(id: 'mr-reachable-1')]);
        await settle();
        expect(composerCandidatesLoad(session), isA<ForwardCandidatesReady>());
        expect(session.state.eligible, {'mr-reachable-1'});
      },
    );

    test('refresh revokes a recipient still present on the Field', () async {
      final ids = ['a', 'b'];
      final forward = ComposerHarnessForwardRepository(candidateIds: ids);
      final session = (await loadCandidateComposer(
        forward,
        peers: const [
          ConstellationPerson(id: 'a'),
          ConstellationPerson(id: 'b'),
        ],
      )).composer..start(BeaconKind.post, Offset.zero);
      await settle();
      expect(session.state.eligible, {'a', 'b'});
      session
        ..toggleManualSelection()
        ..restoreRecipients({'b'}, const {});
      expect(session.state.selected, {'b'});
      ids.remove('b');
      session.refreshPeople();
      await settle();
      expect(session.state.eligible, {'a'});
      expect(session.state.selected, isNot(contains('b')));
      session.toggleMapRecipient('b');
      expect(session.state.selected, isNot(contains('b')));
    });

    test('only the newest refresh can publish eligibility and names', () async {
      final older = Completer<Iterable<Profile>>();
      final newer = Completer<Iterable<Profile>>();
      final reads = [
        Future<Iterable<Profile>>.value(const [Profile(id: 'initial')]),
        older.future,
        newer.future,
      ];
      final (:field, composer: session) = await loadCandidateComposer(
        ComposerHarnessForwardRepository(load: () => reads.removeAt(0)),
        peers: const [],
      );
      session.start(BeaconKind.post, Offset.zero);
      await settle();
      expect(session.state.eligible, {'initial'});
      session
        ..refreshPeople()
        ..refreshPeople();
      newer.complete(const [Profile(id: 'new', displayName: 'Nina')]);
      await settle();
      expect(session.state.eligible, {'new'});
      expect(field.composerPersonName('new'), 'Nina');
      older.complete(const [Profile(id: 'old', displayName: 'Olga')]);
      await settle();
      expect(session.state.eligible, {'new'});
      expect(field.composerPersonName('old'), 'old');
      expect(field.composerPersonName('new'), 'Nina');
    });

    test(
      'a cancelled session cannot overwrite the next audience or names',
      () async {
        final first = Completer<Iterable<Profile>>();
        final second = Completer<Iterable<Profile>>();
        final reads = [first.future, second.future];
        final (:field, composer: session) = await loadCandidateComposer(
          ComposerHarnessForwardRepository(load: () => reads.removeAt(0)),
          peers: const [],
        );
        session.start(BeaconKind.post, Offset.zero);
        await settle();
        await session.cancel();
        await session.finish();
        session.start(BeaconKind.post, Offset.zero);
        second.complete(const [Profile(id: 'b1', displayName: 'Bob')]);
        await settle();
        expect(session.state.eligible, {'b1'});
        expect(field.composerPersonName('b1'), 'Bob');
        first.complete(const [Profile(id: 'a1', displayName: 'Alice')]);
        await settle();
        expect(session.state.eligible, {'b1'});
        expect(field.composerPersonName('a1'), 'a1');
        expect(field.composerPersonName('b1'), 'Bob');
      },
    );
  });

  group('ForwardCubit.setSelection', () {
    test(
      'replaces the selected set and keeps every stored note until the draft resets (#893)',
      () {
        final forward = ForwardCubit(
          beaconId: 'b',
          embedded: true,
          effects: effects,
          debugSkipInitialLoad: true,
          debugInitialState: const ForwardState(
            beaconId: 'b',
            selectedIds: {'Ua', 'Ub'},
            perRecipientNotes: {'Ua': 'one', 'Ub': 'two'},
          ),
        );
        addTearDown(forward.close);

        forward.setSelection({'Ub', 'Uc'});

        expect(forward.state.selectedIds, {'Ub', 'Uc'});
        expect(forward.state.perRecipientNotes, {'Ua': 'one', 'Ub': 'two'});
      },
    );
  });

  group('composer start', () {
    test(
      'selects nobody and pushes an empty selection even with people right '
      'next to the start point',
      () async {
        composer.start(BeaconKind.post, Offset.zero);
        final forward = await touch();

        expect(composer.state.selected, isEmpty);
        expect(forward.state.selectedIds, isEmpty);
      },
    );
  });

  group('composer start before any edit', () {
    test('selects nobody and creates no draft', () async {
      composer.start(BeaconKind.post, Offset.zero);
      await settle();

      expect(composer.state.selected, isEmpty);
      expect(composer.forwardCubit, isNull);
      expect(write.createdFields, isEmpty);
    });
  });

  group('composer intents', () {
    test(
      'toggling a selected person removes it in selection and forward',
      () async {
        composer.start(BeaconKind.post, Offset.zero);
        final forward = await touch();
        await composer.toggle('Ua');
        await composer.toggle('Ub');
        await settle();
        expect(forward.state.selectedIds, {'Ua', 'Ub'});

        await composer.toggle('Ub');
        await settle();

        expect(composer.state.selected, {'Ua'});
        expect(forward.state.selectedIds, {'Ua'});
      },
    );

    test('a list-picker toggle behaves like a graph toggle', () async {
      composer.start(BeaconKind.post, Offset.zero);
      final forward = await touch();

      await composer.toggle('Ue');
      await composer.toggle('Ua');
      await settle();
      expect(forward.state.selectedIds, {'Ua', 'Ue'});

      await composer.toggle('Ue');
      await settle();
      expect(composer.state.selected, {'Ua'});
      expect(forward.state.selectedIds, {'Ua'});
    });

    test('moving the draft onto or past people changes no recipient', () async {
      composer.start(BeaconKind.post, Offset.zero);
      final forward = await touch();
      await composer.toggle('Ub');
      await settle();

      for (final at in [..._positions.values, const Offset(-500, 0)]) {
        composer.moveDraft(at);
        await settle();
        expect(composer.state.selected, {'Ub'}, reason: 'draft at $at');
        expect(forward.state.selectedIds, {'Ub'}, reason: 'draft at $at');
      }
    });
  });

  group('composer draft lifecycle', () {
    test('cancelling an untouched composer makes no server call', () async {
      composer.start(BeaconKind.post, Offset.zero);

      await composer.cancel();
      await settle();

      expect(write.createdFields, isEmpty);
      expect(write.deletedIds, isEmpty);
    });

    test('the first content edit creates exactly one Post draft', () async {
      composer.start(BeaconKind.post, Offset.zero);

      await composer.contentChanged();
      await composer.contentChanged();

      expect(write.createdFields, hasLength(1));
      expect(write.createdFields.single.kind, BeaconKind.post);
      expect(composer.forwardCubit?.state.beaconId, 'server-beacon');
      expect(forwards, hasLength(1), reason: 'one forward cubit per draft');
      expect(identical(composer.forwardCubit, forwards.single), isTrue);
      expect(composer.forwardCubit!.state.selectedIds, isEmpty);
      expect(composer.state.selected, isEmpty);
      expect(write.deletedIds, isEmpty);
    });

    test(
      'a recipient change alone creates no draft (hand-off carries selection)',
      () async {
        composer.start(BeaconKind.request, Offset.zero);
        await composer.toggle('Ub');
        await settle();
        await composer.toggle('Ud');
        await settle();

        expect(write.createdFields, isEmpty);
      },
    );

    test(
      'cancelling after only a recipient change deletes nothing',
      () async {
        composer.start(BeaconKind.request, Offset.zero);
        await composer.toggle('Ub');
        await settle();

        await composer.cancel();
        await settle();

        expect(write.createdFields, isEmpty);
        expect(write.deletedIds, isEmpty);
      },
    );

    test('cancelling a touched composer deletes the draft once', () async {
      composer.start(BeaconKind.post, Offset.zero);
      await touch();

      await composer.cancel();
      await settle();

      expect(write.deletedIds, ['server-beacon']);
    });

    test(
      'a draft created after cancel is deleted and changes no state',
      () async {
        final hold = write.createHold = Completer<void>();
        composer.start(BeaconKind.post, Offset.zero);
        final pending = composer.contentChanged();
        await settle();
        final stateBefore = composer.state;
        final selectedBefore = composer.state.selected;
        final emissions = <Object?>[];
        final sub = composer.stream.listen(emissions.add);
        addTearDown(sub.cancel);

        final cancelling = composer.cancel();
        hold.complete();
        await pending;
        await cancelling;
        await settle();

        expect(write.deletedIds, ['server-beacon']);
        expect(composer.forwardCubit, isNull);
        expect(emissions, isEmpty);
        expect(composer.state, stateBefore);
        expect(composer.state.selected, selectedBefore);
        expect(forwards, isEmpty);
      },
    );
  });
  group('ending a session', () {
    test(
      'finishing a session releases the draft and keeps only explicit handoff recipients',
      () async {
        composer.start(BeaconKind.post, Offset.zero);
        await composer.toggle('Ua');
        composer
          ..toggleManualSelection()
          ..toggleMapRecipient('Ue');
        expect(composer.state.selected, {'Ua', 'Ue'});

        await composer.contentChanged();
        final handoff = composer.fullFormHandoff()!;
        await composer.finish();
        expect(composer.createCubit, isNull);
        expect(composer.forwardCubit, isNull);
        expect(handoff.recipientIds, {'Ua', 'Ue'});
      },
    );
  });
}
