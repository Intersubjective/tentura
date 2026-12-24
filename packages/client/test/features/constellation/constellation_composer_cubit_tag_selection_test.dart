// Tag picks in the graph composer are explicit recipient intent: a tag adds
// the people who were eligible when it was picked, taking a tag back removes
// only what that tag contributed (other tags and people added by hand stay),
// and a person excluded by hand stays out until the viewer deliberately adds
// them again. Where people sit next to the draft never matters. The embedded
// ForwardCubit mirrors the result; no tag data goes to the draft.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

// Everyone sits right next to the point where the composer starts.
const _positions = <String, Offset>{
  'Ua': Offset(10, 0),
  'Ub': Offset(20, 0),
  'Uc': Offset(30, 0),
  'Ud': Offset(0, 10),
};

void main() {
  late FakeUiEffectPort effects;
  late ConstellationComposerCubit composer;
  late List<ForwardCubit> forwards;
  late Set<String> eligibleNow;

  setUp(() {
    effects = FakeUiEffectPort();
    forwards = [];
    eligibleNow = {..._positions.keys};
    composer = ConstellationComposerCubit(
      positions: const {},
      eligible: const {},
      peopleSnapshot: () async =>
          (positions: _positions, eligible: {...eligibleNow}),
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

  Future<void> startPost() async {
    composer.start(BeaconKind.post, Offset.zero);
    await settle();
  }

  Future<void> refreshPeople() async {
    composer.refreshPeople();
    await settle();
  }

  Future<ForwardCubit> touch() async {
    await composer.contentChanged();
    await settle();
    return composer.forwardCubit!;
  }

  Set<String> selected() => composer.state.selected;

  group('overlapping tag contributions', () {
    test('removing one tag keeps the people another tag still holds', () async {
      await startPost();

      composer
        ..toggleTag('t1', ['Ua', 'Ub'])
        ..toggleTag('t2', ['Ub', 'Uc']);
      expect(selected(), {'Ua', 'Ub', 'Uc'});

      composer.toggleTag('t1', ['Ua', 'Ub']);
      expect(selected(), {'Ub', 'Uc'});

      composer.toggleTag('t2', ['Ub', 'Uc']);
      expect(selected(), isEmpty);
    });

    test('removing a tag keeps a person added by hand', () async {
      await startPost();

      await composer.toggle('Ua');
      expect(selected(), {'Ua'});

      composer.toggleTag('t1', ['Ua', 'Ub']);
      expect(selected(), {'Ua', 'Ub'});

      composer.toggleTag('t1', ['Ua', 'Ub']);
      expect(selected(), {'Ua'});
    });
  });

  group('explicit exclusion', () {
    test('a chip removal wins over later tags and refreshes until the person '
        'is added again by hand', () async {
      await startPost();

      composer.toggleTag('t1', ['Ua', 'Ub']);
      expect(selected(), {'Ua', 'Ub'});

      await composer.toggle('Ua');
      expect(selected(), {'Ub'});

      composer.toggleTag('t2', ['Ua', 'Uc']);
      expect(selected(), {'Ub', 'Uc'});

      await refreshPeople();
      expect(selected(), {'Ub', 'Uc'});

      await composer.toggle('Ua');
      expect(selected(), {'Ua', 'Ub', 'Uc'});
    });

    test('a map tap exclusion wins over a later tag until a map tap adds the '
        'person again', () async {
      await startPost();
      composer
        ..toggleManualSelection()
        ..toggleTag('t1', ['Ua', 'Ub'])
        ..toggleMapRecipient('Ua');
      expect(selected(), {'Ub'});

      composer.toggleTag('t2', ['Ua', 'Uc']);
      expect(selected(), {'Ub', 'Uc'});

      composer.toggleMapRecipient('Ua');
      expect(selected(), {'Ua', 'Ub', 'Uc'});
    });

    // The recipient list in the sheet and a chip's remove button both route
    // to `toggle`; the full form returns its recipients through
    // `restoreRecipients`.
    test('an exclusion survives tags and refreshes until the full form '
        'deliberately sends the person back', () async {
      await startPost();
      composer.toggleTag('t1', ['Ua', 'Ub']);
      await composer.toggle('Ua');
      composer.toggleTag('t2', ['Ua', 'Uc']);
      await refreshPeople();
      expect(selected(), {'Ub', 'Uc'});

      composer.restoreRecipients({'Ub', 'Uc'}, const {});
      expect(selected(), {'Ub', 'Uc'}, reason: 'leaving Ua out keeps it out');

      composer.restoreRecipients({'Ua', 'Ub', 'Uc'}, const {});
      expect(selected(), {'Ua', 'Ub', 'Uc'});

      // Re-added once, Ua is held by hand: taking a tag back keeps it.
      composer.toggleTag('t2', ['Ua', 'Uc']);
      expect(selected(), containsAll(['Ua', 'Ub']));
    });
  });

  group('frozen tag contributions', () {
    test('a tag contributes only the members eligible when it was picked; a '
        'member who becomes ineligible drops out', () async {
      eligibleNow = {'Ua'};
      await startPost();

      composer.toggleTag('t1', ['Ua', 'Ub']);
      expect(selected(), {'Ua'});

      eligibleNow = {'Ua', 'Ub'};
      await refreshPeople();
      expect(composer.state.eligible, {'Ua', 'Ub'});
      expect(
        selected(),
        {'Ua'},
        reason: 'a later refresh does not widen what the tag picked',
      );

      eligibleNow = {'Ub'};
      await refreshPeople();
      expect(selected(), isEmpty);
    });
  });

  test('the forward cubit mirrors the tag selection and its removal', () async {
    await startPost();
    final forward = await touch();
    expect(forward.state.selectedIds, isEmpty);

    composer.toggleTag('t1', ['Ud', 'Ua']);
    expect(forward.state.selectedIds, {'Ua', 'Ud'});

    composer.toggleTag('t1', ['Ud', 'Ua']);
    expect(forward.state.selectedIds, isEmpty);
  });

  test(
    'the full-form hand-off carries exactly the people a tag picked',
    () async {
      await startPost();
      composer.toggleTag('t1', ['Ud']);

      final handoff = composer.fullFormHandoff()!;

      expect(handoff.recipientIds, {'Ud'});
    },
  );

  test('tag picks stay as they were while the draft moves', () async {
    await startPost();
    composer.toggleTag('t1', ['Ud']);

    for (final at in _positions.values) {
      composer.moveDraft(at);
      expect(selected(), {'Ud'});
    }
  });
}
