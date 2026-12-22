import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/ui/widget/person_own_tag_chip.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_people_tags_repository.dart';
import '../../support/phone_surface.dart';
import '../../support/tag_participants_harness.dart';
import '../../support/tag_participants_phone_checks.dart';

Finder get _faces =>
    find.descendant(of: tagStack, matching: find.byType(TenturaAvatar));
Finder get _more => find.descendant(
  of: tagStack,
  matching: find.textContaining(RegExp(r'^\+\d+$')),
);

void main() {
  for (final (language, label, title) in [
    ('en', tagParticipantsEn, 'New tag'),
    ('ru', tagParticipantsRu, 'Новый тег'),
  ]) {
    testWidgets('the editor explains the scope and privacy of participant '
        'tagging in $language', (tester) async {
      await registerParticipantTags(FakePeopleTagsRepository());
      final locale = Locale(language);
      await pumpTagParticipantsOverflow(
        tester,
        state: tagParticipantsState(),
        locale: locale,
      );
      await openRequestOverflow(tester);
      await selectTagParticipants(tester, label);
      expect(inTagDialog(find.text(title)), findsOneWidget);
      expectTagParticipantsExplanation(tester, locale);
      expect(
        tester.widget<TextField>(tagNameField).decoration?.labelText,
        lookupL10n(locale).peopleTagsEditorName,
      );
      expect(
        tester.widget<TextField>(tagGlyphField).decoration?.labelText,
        lookupL10n(locale).peopleTagsEditorGlyph,
      );
      expect(tagSave, findsOneWidget);
      expect(
        inTagDialog(
          find.text(
            MaterialLocalizations.of(
              tester.element(tagDialog),
            ).cancelButtonLabel,
          ),
        ),
        findsOneWidget,
      );
      for (final color in tagColorNames(lookupL10n(locale))) {
        expect(tagSwatch(color), findsOneWidget);
      }
    });
  }

  testWidgets('short lists show every face with no count tile', (tester) async {
    await registerParticipantTags(FakePeopleTagsRepository());
    await pumpTagParticipantsOverflow(
      tester,
      state: tagParticipantsState(helpers: [tagBob, tagCarol]),
    );
    await openRequestOverflow(tester);
    await selectTagParticipants(tester, tagParticipantsEn);
    expect(
      tester.widgetList<TenturaAvatar>(_faces).map((w) => w.profile.id),
      unorderedEquals([tagAnn.id, tagCarol.id]),
    );
    expect(_more, findsNothing);
  });

  testWidgets(
    'the only member can open the editor without a participant stack',
    (tester) async {
      await registerParticipantTags(FakePeopleTagsRepository());
      await pumpTagParticipantsOverflow(
        tester,
        state: tagParticipantsState(viewer: tagAnn, helpers: []),
      );
      await openRequestOverflow(tester);
      await selectTagParticipants(tester, tagParticipantsEn);
      expectTagParticipantsExplanation(tester, const Locale('en'));
      expect(tagStack, findsNothing);
    },
  );

  testWidgets(
    'a long list keeps a limited set of faces but announces all names',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await registerParticipantTags(FakePeopleTagsRepository());
        await pumpTagParticipantsOverflow(
          tester,
          state: tagParticipantsState(helpers: longNamedHelpers),
        );
        await openRequestOverflow(tester);
        await selectTagParticipants(tester, tagParticipantsEn);
        final visible = _faces.evaluate().length;
        expect(visible, inInclusiveRange(1, 11));
        expect(_more, findsOneWidget);
        expect(tester.widget<Text>(_more).data, '+${12 - visible}');
        expect(
          tester.getCenter(_more).dx,
          greaterThan(tester.getCenter(_faces.last).dx),
        );
        expectTagStackNames(tester, [tagAnn, ...longNamedHelpers.skip(1)]);

        // Reopen with exactly the number of people the stack can display.
        await tester.tap(inTagDialog(find.text('Cancel')));
        await tester.pumpAndSettle();
        await pumpTagParticipantsOverflow(
          tester,
          state: tagParticipantsState(
            helpers: longNamedHelpers.take(visible).toList(),
          ),
        );
        await openRequestOverflow(tester);
        await selectTagParticipants(tester, tagParticipantsEn);
        expect(_faces, findsNWidgets(visible));
        expect(_more, findsNothing);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'visible faces carry all and only that person’s own tag markers',
    (tester) async {
      await registerParticipantTags(
        FakePeopleTagsRepository(
          tagList: const [crew, ride, walk],
          memberList: [
            PersonTagMembers(tagId: crew.id, personIds: [tagCarol.id]),
            PersonTagMembers(tagId: ride.id, personIds: [tagEve.id]),
            PersonTagMembers(tagId: walk.id, personIds: [tagEve.id]),
          ],
        ),
      );
      await pumpTagParticipantsOverflow(tester, state: tagParticipantsState());
      await openRequestOverflow(tester);
      await selectTagParticipants(tester, tagParticipantsEn);
      final faceIds = tester
          .widgetList<TenturaAvatar>(_faces)
          .map((w) => w.profile.id);
      expect(faceIds, unorderedEquals([tagAnn.id, tagCarol.id, tagEve.id]));
      final swatchGlyphs = {
        for (final color in tagColorNames(lookupL10n(const Locale('en'))))
          ...find
              .descendant(of: tagSwatch(color), matching: find.byType(TagGlyph))
              .evaluate(),
      };
      final glyphsByPerson = <String, List<String>>{
        for (final id in faceIds) id: [],
      };
      for (final element in inTagDialog(find.byType(TagGlyph)).evaluate()) {
        if (swatchGlyphs.contains(element)) continue;
        final glyph = element.widget as TagGlyph;
        final marker = find.byWidget(glyph);
        final ownChip = find.ancestor(
          of: marker,
          matching: find.byType(PersonOwnTagChip),
        );
        final String personId;
        if (ownChip.evaluate().isNotEmpty) {
          personId = tester.widget<PersonOwnTagChip>(ownChip).personId;
        } else {
          // Bare glyphs and design-system chips are associated visually with
          // the closest face, not just displayed somewhere in the dialog.
          final x = tester.getCenter(marker).dx;
          final closest = _faces
              .evaluate()
              .map((e) => find.byWidget(e.widget))
              .reduce(
                (a, b) =>
                    (tester.getCenter(a).dx - x).abs() <=
                        (tester.getCenter(b).dx - x).abs()
                    ? a
                    : b,
              );
          personId = tester.widget<TenturaAvatar>(closest).profile.id;
        }
        expect(glyphsByPerson, contains(personId));
        glyphsByPerson[personId]!.add(glyph.glyph);
      }
      expect(glyphsByPerson[tagAnn.id], isEmpty, reason: 'Ann has no own tag');
      expect(glyphsByPerson[tagCarol.id], [crew.glyph]);
      expect(
        glyphsByPerson[tagEve.id],
        unorderedEquals([ride.glyph, walk.glyph]),
      );
    },
  );

  testWidgets(
    'phone menu, dialog actions and colour targets are at least 48 dp at default text size',
    (tester) async {
      await usePhoneSurface(tester);
      await registerParticipantTags(FakePeopleTagsRepository());
      await pumpTagParticipantsOverflow(tester, state: tagParticipantsState());
      await openRequestOverflow(tester);
      final label = find.text(tagParticipantsEn);
      expect(label, findsOneWidget);
      final item = find.ancestor(
        of: label,
        matching: find.byType(PopupMenuItem<String>),
      );
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      expectMinimumTagTarget(tester, item);
      await selectTagParticipants(tester, tagParticipantsEn);
      await tester.enterText(tagNameField, 'Crew2');
      await tester.pumpAndSettle();
      expectMinimumTagTarget(tester, tagSave);
      expectMinimumTagTarget(
        tester,
        inTagDialog(find.widgetWithText(TextButton, 'Cancel')),
      );
      for (final color in tagColorNames(lookupL10n(const Locale('en')))) {
        final target = tagSwatch(color);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expectMinimumTagTarget(tester, target);
      }
    },
  );

  testWidgets(
    'the large-text Russian phone dialog scrolls and keeps 48 dp controls reachable',
    (tester) async {
      await usePhoneSurface(tester);
      await checkTagParticipantsPhone(tester);
    },
  );
}
