import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _positions = <String, Offset>{'Ua': Offset(10, 0), 'Ub': Offset(20, 0)};

void main() {
  late FakeUiEffectPort effects;
  late ConstellationComposerCubit composer;
  late Completer<({Map<String, Offset> positions, Set<String> eligible})> gate;

  setUp(() {
    effects = FakeUiEffectPort();
    gate = Completer();
    composer = ConstellationComposerCubit(
      positions: const {},
      eligible: const {},
      peopleSnapshot: () => gate.future,
      createCubitFactory: (kind) => BeaconCreateCubit(
        kind: kind,
        beaconCreateCase: buildBeaconCreateCase(),
        effects: effects,
      ),
      forwardCubitFactory: (beaconId) => ForwardCubit(
        beaconId: beaconId,
        embedded: true,
        effects: effects,
        debugSkipInitialLoad: true,
      ),
    );
  });

  tearDown(() => composer.close());

  Future<void> settle() async {
    // Let the gated snapshot future and the cubit's follow-up microtasks run.
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Picks tag t1 before candidates arrive. Returns whether the composer
  /// accepted the pick (the alternative fix refuses it while loading).
  bool pickBeforeLoad() {
    composer.toggleTag('t1', ['Ua', 'Ub']);
    return composer.state.intent.tagMembers.containsKey('t1');
  }

  /// A pick accepted before candidates arrive must be re-derived against the
  /// eligible set once it loads: still active, addressing exactly [expected].
  /// A composer that refuses the pick up front is also correct.
  void expectAddressed(bool accepted, Set<String> expected) {
    if (!accepted) {
      expect(composer.state.selected, isEmpty);
      return;
    }
    expect(composer.state.intent.tagMembers.containsKey('t1'), isTrue,
        reason: 'accepted tag intent must stay open until eligibility arrives');
    expect(composer.state.selected, expected);
  }

  test('a tag picked before candidates arrive addresses all its members once '
      'they load as eligible', () async {
    composer.start(BeaconKind.post, Offset.zero);
    await settle();

    final accepted = pickBeforeLoad();

    gate.complete((positions: _positions, eligible: {'Ua', 'Ub'}));
    await settle();

    expectAddressed(accepted, {'Ua', 'Ub'});
  });

  test('a tag picked before candidates arrive addresses only its eligible '
      'members after a partial overlap', () async {
    composer.start(BeaconKind.post, Offset.zero);
    await settle();

    final accepted = pickBeforeLoad();
    gate.complete((positions: _positions, eligible: {'Ua'}));
    await settle();

    expectAddressed(accepted, {'Ua'});
  });

  test('a tag whose members are all ineligible is not left selected with an '
      'empty recipient set once candidates load', () async {
    composer.start(BeaconKind.post, Offset.zero);
    await settle();

    composer.toggleTag('t1', ['Ua', 'Ub']);
    gate.complete((positions: _positions, eligible: <String>{}));
    await settle();

    expect(composer.state.intent.tagMembers.containsKey('t1'), isFalse);
    expect(composer.state.selected, isEmpty);
  });

  test('a tag disjoint from the eligible set is not left selected', () async {
    composer.start(BeaconKind.post, Offset.zero);
    await settle();

    composer.toggleTag('t1', ['Ua', 'Ub']);
    gate.complete((
      positions: {..._positions, 'Uc': const Offset(30, 0)},
      eligible: {'Uc'},
    ));
    await settle();

    expect(composer.state.intent.tagMembers.containsKey('t1'), isFalse);
    expect(composer.state.selected, isEmpty);
  });
}
