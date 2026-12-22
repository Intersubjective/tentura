import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fake_people_tags_repository.dart';
import 'tag_participants_harness.dart';

final longNamedHelpers = [
  tagBob,
  for (var i = 1; i <= 11; i++)
    Profile(id: 'helper-$i', displayName: 'Александра Фёдоровна Участник $i'),
];

List<String> tagColorNames(L10n l10n) => [
  l10n.peopleTagsColorRed,
  l10n.peopleTagsColorOrange,
  l10n.peopleTagsColorAmber,
  l10n.peopleTagsColorGreen,
  l10n.peopleTagsColorTeal,
  l10n.peopleTagsColorBlue,
  l10n.peopleTagsColorViolet,
  l10n.peopleTagsColorPink,
];

Finder tagSwatch(String color) => inTagDialog(
  find.byWidgetPredicate((w) => w is Semantics && w.properties.label == color),
);

Finder get crewMarker => inTagDialog(
  find.byWidgetPredicate((w) => w is TagGlyph && w.glyph == 'C'),
);

Future<void> registerParticipantTags(
  FakePeopleTagsRepository repository,
) async {
  final rig = await PeopleTagsTestRig.create(repository);
  GetIt.I.registerSingleton<PeopleTagsCase>(rig.peopleTags);
  addTearDown(() async {
    await GetIt.I.unregister<PeopleTagsCase>();
    await rig.dispose();
  });
}

const crew = PersonTag(id: 'crew', name: 'Crew', glyph: 'C', color: 0, ord: 0);
const ride = PersonTag(id: 'ride', name: 'Ride', glyph: 'R', color: 1, ord: 1);
const walk = PersonTag(id: 'walk', name: 'Walk', glyph: 'W', color: 2, ord: 2);

void expectTagStackNames(WidgetTester tester, Iterable<Profile> others) {
  expect(tagStack, findsOneWidget);
  final announcement = find.descendant(
    of: tagStack,
    matching: find.bySemanticsLabel(
      RegExp(RegExp.escape(others.first.displayName)),
    ),
  );
  expect(announcement, findsOneWidget);
  final label = tester.getSemantics(announcement).label;
  for (final p in others) {
    expect(
      label,
      matches(RegExp('${RegExp.escape(p.displayName)}(?![0-9])')),
      reason: 'Announce ${p.displayName}',
    );
  }
  expect(label, isNot(contains(tagBob.displayName)));
}

void expectMinimumTagTarget(WidgetTester tester, Finder target) {
  expect(target.hitTestable(), findsOneWidget);
  final size = tester.getSize(target);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
}

/// Scroll using touch gestures, not animation to an element's exact offset.
/// The loop is bounded if content is clipped or scroll input goes elsewhere.
Future<void> reachTagDialogControl(
  WidgetTester tester,
  Finder scrollable,
  Finder target,
) async {
  expect(target, findsOneWidget);
  final viewport = tester.getRect(scrollable);
  final position = tester.state<ScrollableState>(scrollable).position;
  final initialPixels = position.pixels;
  for (var attempt = 0; attempt < 20; attempt++) {
    if (target.hitTestable().evaluate().isNotEmpty) return;
    final fromBottom = tester.getCenter(target).dy > viewport.center.dy;
    // Give the browser a real touch drag, rather than a zero-duration jump
    // whose events can all arrive in one frame on a live binding.
    await tester.timedDragFrom(
      Offset(viewport.center.dx + viewport.width / 4, viewport.center.dy),
      Offset(0, viewport.height / (fromBottom ? -3 : 3)),
      const Duration(milliseconds: 350),
    );
    await tester.pumpAndSettle();
  }
  expect(
    target.hitTestable(),
    findsOneWidget,
    reason:
        'Reachable by touch scrolling (target ${tester.getRect(target)}, '
        'viewport $viewport, scroll $initialPixels → ${position.pixels} of '
        '${position.maxScrollExtent})',
  );
}

Future<void> checkTagParticipantsPhone(WidgetTester tester) async {
  final semantics = tester.ensureSemantics();
  try {
    final saves = <(String, String?)>[];
    await registerParticipantTags(
      FakePeopleTagsRepository(
        createTag: (name, fromBeaconId) {
          saves.add((name, fromBeaconId));
          return PersonTag(
            id: 'saved',
            name: name,
            glyph: '',
            color: 7,
            ord: 1,
          );
        },
        tagList: const [crew],
        // Whichever participants fit in the stack, at least one has an own tag.
        memberList: [
          PersonTagMembers(
            tagId: crew.id,
            personIds: [
              tagAnn.id,
              for (final p in longNamedHelpers.skip(1)) p.id,
            ],
          ),
        ],
      ),
    );
    const locale = Locale('ru');
    final request = tagParticipantsState(helpers: longNamedHelpers);
    await pumpTagParticipantsOverflow(
      tester,
      state: request,
      locale: locale,
      scaler: const TextScaler.linear(2),
    );
    await openRequestOverflow(tester);
    final label = find.text(tagParticipantsRu);
    expect(label, findsOneWidget);
    final menuItem = find.ancestor(
      of: label,
      matching: find.byType(PopupMenuItem<String>),
    );
    await tester.ensureVisible(menuItem);
    await tester.pumpAndSettle();
    expect(tester.getSize(menuItem).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
    await selectTagParticipants(tester, tagParticipantsRu);
    expect(tester.takeException(), isNull);
    expect(MediaQuery.textScalerOf(tester.element(tagDialog)).scale(10), 20);

    final cancel = inTagDialog(
      find.widgetWithText(
        TextButton,
        MaterialLocalizations.of(tester.element(tagDialog)).cancelButtonLabel,
      ),
    );
    final viewport = find
        .ancestor(
          of: tagNameField,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical,
          ),
        )
        .first;
    Future<void> reach(Finder target) async {
      await reachTagDialogControl(tester, viewport, target);
      expectMinimumTagTarget(tester, cancel);
      expectMinimumTagTarget(tester, tagSave);
      expect(tester.takeException(), isNull);
    }

    expectTagParticipantsExplanation(tester, locale);
    await reach(tagParticipantsExplanationStart(locale).first);
    await reach(tagStack);
    expectTagStackNames(tester, [tagAnn, ...longNamedHelpers.skip(1)]);
    expect(crewMarker, findsWidgets);
    for (final element in crewMarker.evaluate().toList()) {
      await reach(find.byWidget(element.widget));
    }
    await reach(tagNameField);
    await tester.tap(tagNameField);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: tagNameField,
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    await tester.enterText(tagNameField, 'Crew2');
    await tester.pumpAndSettle();
    await reach(tagGlyphField);
    for (final color in tagColorNames(lookupL10n(locale))) {
      final swatch = tagSwatch(color);
      await reach(swatch);
      expectMinimumTagTarget(tester, swatch);
      await tester.tap(swatch);
      await tester.pumpAndSettle();
      expect(tester.widget<Semantics>(swatch).properties.selected, isTrue);
    }
    expect(tester.widget<FilledButton>(tagSave).onPressed, isNotNull);
    await tester.tap(tagSave);
    await tester.pumpAndSettle();
    expect(tagDialog, findsNothing);
    expect(saves, [('Crew2', request.beacon.id)]);
    await openRequestOverflow(tester);
    await selectTagParticipants(tester, tagParticipantsRu);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(tagDialog, findsNothing);
    expect(saves, hasLength(1));
    expect(tester.takeException(), isNull);
  } finally {
    semantics.dispose();
  }
}
