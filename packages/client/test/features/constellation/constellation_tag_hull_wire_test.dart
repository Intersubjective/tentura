import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';

import '../../../integration_test/support/field_tag_menu.dart';
import '../../support/ciede2000.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

Map<String, dynamic> _tagWire(PersonTag tag) => {
  '__typename': 'PersonTag',
  'id': tag.id,
  'name': tag.name,
  'glyph': tag.glyph,
  'color': tag.color,
  'ord': tag.ord,
  'count': 0,
  'countOffField': 0,
};

void main() {
  for (final brightness in Brightness.values) {
    for (final surface in [
      kPhoneSurface,
      const Size(390, 844),
      const Size(1440, 900),
    ]) {
      testWidgets(
        'wire tag hue stays separate from attention on the $brightness Field at $surface',
        (
          tester,
        ) async {
          final scale = surface == kPhoneSurface ? 1.3 : 1.0;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await withHullDragField(
            tester,
            (_) async {
              final chip = fieldTagChip('Соседи');
              expect(chip, findsOneWidget);
              expect(fieldHullLabel('Соседи'), findsOneWidget);
              expect(tester.widget<PersonTagChip>(chip).colorIndex, 0);
              final context = tester.element(chip);
              expect(Localizations.localeOf(context).languageCode, 'ru');
              expect(MediaQuery.textScalerOf(context).scale(10), 10 * scale);
              final glyph = tester.widget<Text>(
                find.descendant(
                  of: chip,
                  matching: find.text('С'),
                ),
              );
              final accent =
                  glyph.style?.color ?? fail('The tag glyph has no accent');
              expect(
                tester.renderObject(
                  find.byKey(ConstellationTagHullLayer.hullKey('tag-a')),
                ),
                paints..path(
                  color: accent.withValues(alpha: 0.18),
                  style: PaintingStyle.fill,
                ),
              );
              expect(
                ciede2000(
                  labFromSrgb(accent),
                  labFromSrgb(context.tt.attention),
                ),
                greaterThanOrEqualTo(20),
              );
              expect(tester.takeException(), isNull);
            },
            arranging: false,
            brightness: brightness,
            surface: surface,
          );
        },
      );
    }
  }

  group('tag hull memberships on the wire', () {
    test(
      'PersonTags and PersonTagMemberships map to the field hull tag ids',
      () async {
        const tags = [
          tagLensNeighbour,
          tagLensWorkshop,
          tagLensGarden,
          tagLensEmpty,
        ];
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'PersonTags': {
              '__typename': 'query_root',
              'personTags': [for (final tag in tags) _tagWire(tag)],
            },
            'PersonTagMemberships': {
              '__typename': 'query_root',
              'personTagMemberships': [
                for (final m in [
                  for (final entry in tagLensMemberships)
                    if (entry.tagId != tagLensNeighbour.id)
                      entry
                    else
                      PersonTagMembers(
                        tagId: entry.tagId,
                        personIds: [...entry.personIds, 'PHanna0000001'],
                      ),
                ])
                  {
                    '__typename': 'PersonTagMembership',
                    'tagId': m.tagId,
                    'personIds': m.personIds,
                    'inherited': <Map<String, dynamic>>[],
                  },
              ],
            },
          },
          sent,
          (remote) async {
            final sync = buildTestRealtimeSync();
            addTearDown(() async => sync.port.dispose());
            final repository = PeopleTagsRepository(remote);
            final peopleTags = PeopleTagsCase(
              repository,
              sync.case_,
              env: const Env(),
              logger: Logger('ConstellationTagHullWireTest'),
            );
            addTearDown(() async => peopleTags.dispose());
            await peopleTags.load();

            expect(
              peopleTags.tags.map((t) => t.id),
              containsAll([
                tagLensNeighbour.id,
                tagLensWorkshop.id,
                tagLensGarden.id,
                tagLensEmpty.id,
              ]),
            );
            expect(peopleTags.peopleInTag(tagLensGarden.id), {
              'ann',
              'bob',
              'cid',
            });
            expect(peopleTags.peopleInTag(tagLensEmpty.id), isEmpty);
            expect(
              peopleTags.peopleInTag(tagLensNeighbour.id),
              contains('PHanna0000001'),
            );
          },
        );
        expect(
          sent.map((s) => s.operationName),
          containsAll(['PersonTags', 'PersonTagMemberships']),
        );
      },
    );
  });
}
