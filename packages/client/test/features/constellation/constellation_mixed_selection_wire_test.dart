@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/mixed_field.dart';
import 'fixtures/selection_categories.dart';
import 'fixtures/tag_move_wire.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Я');

Map<String, dynamic> _response() {
  final now = DateTime.now().toUtc();
  final data = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    contacts: const {'k1': 'Анна'},
    phantoms: [constellationPhantomWire('k1', 'Ира', now: now)],
  );
  final field = data['constellationField'] as Map<String, dynamic>;
  field['requests'] = [
    tagMoveRequest(id: 'k1', authorId: _viewer.id, now: now),
  ];
  field['posts'] = [
    {
      '__typename': 'v2_ConstellationPost',
      'id': 'k2',
      // The phone budget draws one unpinned item per author.
      'authorId': 'k1',
      'rootExcerpt': 'Встреча',
      'lastActivityAt': now.toIso8601String(),
      'expiresAt': now.add(const Duration(days: 1)).toIso8601String(),
      'status': 0,
      'isPinned': false,
      'hiddenReachCount': 0,
      'has_unread': false,
    },
  ];
  return data;
}

void main() {
  testWidgets(
    'Arrange group movement from tag and category choices survives undo and redo until a new drag',
    (tester) =>
        withReplayedTagMove(tester, (h, move, batch, checkDropped) async {
          final selection = h.selection;
          const person = ConstellationAnchorTarget.person;
          await move('eve');
          expect(batch(4).single['targetId'], 'eve');
          expect(selection.state.targets, {
            person('eve'),
          }, reason: 'the next outsider starts a fresh working group');
          expect(selection.state.arranging, isTrue);
        }),
  );
  testWidgets(
    'Field selection categories at 375×667 RU: removing Requests from a Field response keeps both '
    'people and the Post despite matching ids',
    (tester) async {
      await usePhoneSurface(tester);
      final sent = <WireSent>[];
      late ConstellationCubit cubit;
      await tester.runAsync(
        () => withRemoteWire(
          {'ConstellationFieldFetch': _response()},
          sent,
          (remote) async {
            final store = ConstellationStoreFixture(
              ConstellationRepository(remote),
              accountId: _viewer.id,
            );
            cubit = store.createCubit(viewer: _viewer);
            await store.ready();
            await cubit.load().timeout(const Duration(seconds: 15));
          },
        ),
      );
      expect(
        sent.map((r) => r.operationName),
        contains('ConstellationFieldFetch'),
      );
      await pumpConstellationBody(
        tester,
        cubit,
        size: kPhoneSurface,
        disableAnimations: true,
      );
      await boxMixedField(tester, cubit);
      final context = tester.element(selectionBar);
      expect(MediaQuery.sizeOf(context), kPhoneSurface);
      expect(Localizations.localeOf(context), const Locale('ru'));
      expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
      await tapCategory(tester, 'Запросы');
      expect(
        tester.constellationSelectionUnderTest().state.targets,
        orderedEquals([account, phantom, post]),
      );
      expectSelectionCategories(tester, people: 2, posts: 1);
      expect(tester.takeException(), isNull);
    },
  );
}
