// The graph composer starts with nobody selected: recipients come only from
// explicit intent (a hand pick, a tag, a full-form change). Where the draft
// starts, where it moves and who sits next to it never add anyone, for a
// Post or a Request, and the embedded ForwardCubit mirrors that empty
// selection once the server draft exists.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _start = Offset(500, 500);

// Three eligible people placed right beside the start point.
const _beside = <String, Offset>{
  'Ua': Offset(520, 500),
  'Ub': Offset(500, 525),
  'Uc': Offset(470, 490),
};

void main() {
  late FakeUiEffectPort effects;
  late ConstellationComposerCubit composer;
  late List<ForwardCubit> forwards;
  late Map<String, Offset> positionsNow;

  setUp(() {
    effects = FakeUiEffectPort();
    forwards = [];
    positionsNow = _beside;
    composer = ConstellationComposerCubit(
      positions: const {},
      eligible: const {},
      peopleSnapshot: () async =>
          (positions: positionsNow, eligible: positionsNow.keys.toSet()),
      createCubitFactory: (kind) => BeaconCreateCubit(
        kind: kind,
        beaconCreateCase: buildBeaconCreateCase(),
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

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  for (final kind in const [BeaconKind.post, BeaconKind.request]) {
    group('starting a ${kind.name} beside three eligible people', () {
      test('selects nobody once the people have loaded', () async {
        composer.start(kind, _start);
        await settle();

        expect(composer.candidatesLoad.isLoaded, isTrue);
        expect(composer.state.eligible, _beside.keys.toSet());
        expect(composer.state.selected, isEmpty);
      });

      test(
        'mirrors the empty selection into the draft forward cubit',
        () async {
          composer.start(kind, _start);
          await settle();

          await composer.contentChanged();
          await settle();

          expect(composer.forwardCubit, isNotNull);
          expect(composer.forwardCubit!.state.selectedIds, isEmpty);
          expect(composer.fullFormHandoff()!.recipientIds, isEmpty);
        },
      );
    });
  }

  test('moving the draft onto each person selects nobody', () async {
    composer.start(BeaconKind.post, _start);
    await settle();

    for (final entry in _beside.entries) {
      composer.moveDraft(entry.value);
      expect(
        composer.state.selected,
        isEmpty,
        reason: 'draft moved onto ${entry.key}',
      );
    }
  });

  test(
    'moving the draft keeps a hand-picked selection exactly as it was',
    () async {
      composer.start(BeaconKind.post, _start);
      await settle();
      await composer.toggle('Ub');
      expect(composer.state.selected, {'Ub'});

      for (final at in [..._beside.values, const Offset(-900, -900)]) {
        composer.moveDraft(at);
        expect(composer.state.selected, {'Ub'});
      }
    },
  );

  test(
    'people laid out next to the draft after it opened add nobody',
    () async {
      positionsNow = const {};
      composer.start(BeaconKind.request, _start);
      await settle();
      expect(composer.state.selected, isEmpty);

      // The graph lays the candidates out only after the composer opened.
      positionsNow = _beside;
      composer.refreshPeople();
      await settle();

      expect(composer.state.eligible, _beside.keys.toSet());
      expect(composer.state.selected, isEmpty);
    },
  );

  test('a second session beside the same people starts empty again', () async {
    composer.start(BeaconKind.post, _start);
    await settle();
    await composer.toggle('Ua');
    await composer.finish();

    composer.start(BeaconKind.post, _start);
    await settle();

    expect(composer.state.selected, isEmpty);
  });
}
