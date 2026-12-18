@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../integration_test/support/field_tag_menu.dart';
import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_tag_hull_drag_harness.dart';
import '../../support/person_tag_editor_wire_fixture.dart';
import '../constellation/fixtures/selection_categories.dart';

Future<void> _reloadAndCheckMap(
  WidgetTester tester,
  HullDragHarness h,
  int color,
) async {
  final store = GetIt.I<PeopleTagsCase>();
  final before = h.sent.length;
  await tester.runAsync(store.load);
  await pumpHullDragFrames(tester);
  expect(
    h.sent.skip(before).map((r) => r.operationName),
    containsAll(['PersonTags', 'PersonTagMemberships']),
  );
  expect(store.tags.single.color, color);
  expect(store.peopleInTag(blueTagId), {'ann'});
  final chip = fieldTagChip(blueTagName);
  expect(tester.widget<PersonTagChip>(chip).colorIndex, color);
  final accent = tester.element(chip).tagColors.swatchFor(color).accent;
  expect(
    tester.renderObject(
      find.byKey(ConstellationTagHullLayer.hullKey(blueTagId)),
    ),
    paints..something((method, arguments) {
      if (method != #drawPath) return false;
      final paint = arguments[1] as Paint;
      return paint.style == PaintingStyle.fill &&
          paint.color.a > 0 &&
          paint.color.withValues(alpha: 1).toARGB32() == accent.toARGB32();
    }),
  );
  final label = fieldHullLabel(blueTagName);
  expect(
    label,
    findsOneWidget,
    reason: 'the saved tag has a named hull, not just a chip',
  );
  await tester.tap(label);
  await tester.pumpAndSettle();
  expect(tagMenuTitle(blueTagName), findsOneWidget);
  expect(
    tester.widget<TenturaAvatarStack>(tagMenuFaces).profiles.map((p) => p.id),
    ['ann'],
  );
}

void main() {
  testWidgets(
    'Field + Tag persists swatch five through a fresh read into the chip and labelled hull',
    (tester) async {
      await withHullDragField(
        tester,
        (h) async {
          await createBlueTag(
            tester,
            h,
            find.descendant(
              of: find.byType(ConstellationTagRow),
              matching: find.text('+ Tag'),
            ),
          );
          await tester.runAsync(
            () => GetIt.I<PeopleTagsCase>().addToTag(
              personId: 'ann',
              tagId: blueTagId,
            ),
          );
          await _reloadAndCheckMap(tester, h, 5);
        },
        arranging: false,
        locale: const Locale('en'),
        keepWireOpen: true,
        tagResponse: PersonTagWireServer().respond,
      );
    },
  );

  for (final existing in [false, true]) {
    testWidgets(
      'mixed Add to tag (${existing ? 'existing' : 'New'}) keeps every category but only the account appears in the saved tag menu',
      (tester) async {
        final server = PersonTagWireServer(existing: existing);
        final now = DateTime.utc(2026, 11, 7);
        await withHullDragField(
          tester,
          (h) async {
            final targets = [
              ConstellationAnchorTarget.person('ann'),
              const ConstellationAnchorPhantomTarget('private'),
              ConstellationAnchorTarget.beacon('request'),
              ConstellationAnchorTarget.beacon('post-bob'),
            ];
            final field = h.cubit.state.field!;
            expect(field.phantoms.map((p) => p.id), contains('private'));
            expect(field.requests.map((r) => r.id), contains('request'));
            expect(field.posts.map((p) => p.id), contains('post-bob'));
            h.selection.addAll(targets);
            await tester.pumpAndSettle();
            expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
            final copy = L10n.of(tester.element(selectionBar))!;
            await tapTagAction(
              tester,
              find.descendant(
                of: selectionBar,
                matching: find.text(copy.peopleTagsAddToTag),
              ),
            );
            if (existing) {
              await tapTagAction(
                tester,
                find.widgetWithText(CheckboxListTile, blueTagName),
              );
            } else {
              await createBlueTag(
                tester,
                h,
                find.widgetWithText(ListTile, copy.peopleTagsNewTag),
              );
            }
            expect(
              tester
                  .widget<CheckboxListTile>(
                    find.widgetWithText(CheckboxListTile, blueTagName),
                  )
                  .value,
              isTrue,
            );
            expect(h.membershipBatches, isEmpty);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            await flushHullDragWrites(tester);
            expect(h.membershipBatches, [
              [
                {
                  'tagId': blueTagId,
                  'personId': 'ann',
                  'op': 'add',
                  'source': 0,
                },
              ],
            ]);
            expect(h.selection.state.targets, unorderedEquals(targets));
            expectSelectionCategories(tester, people: 2, requests: 1, posts: 1);
            h.selection.clear();
            await tester.pumpAndSettle();
            await _reloadAndCheckMap(tester, h, existing ? 2 : 5);
          },
          arranging: false,
          keepWireOpen: true,
          tagResponse: server.respond,
          surface: const Size(1280, 800),
          locale: const Locale('en'),
          extraFieldData: {
            'phantoms': [constellationPhantomWire('private', 'Ira', now: now)],
            'requests': [
              {
                '__typename': 'v2_ConstellationRequest',
                'id': 'request',
                'authorId': 'ego',
                'title': 'Ladder',
                'status': 0,
                'needs': <String>[],
                'lastActivityAt': now.toIso8601String(),
                'hasCoordinates': false,
                'isMine': true,
                'viewerHasActiveHelpOffer': false,
                'viewerIsRoomParticipant': false,
                'viewerHasForwardEdge': false,
                'helpOfferCount': 0,
                'coverSource': 0,
                'has_unread': false,
              },
            ],
          },
        );
      },
    );
  }
}
