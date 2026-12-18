@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_tag_hull_drag_harness.dart';
import '../../support/person_tag_editor_wire_fixture.dart';

// The draft isn't submitted: its only remote action is tag creation.
final class _UnusedPeople extends Fake implements PhantomRepositoryPort {}

void main() {
  testWidgets(
    'create-person New uses the eight-colour editor and selects the saved chip in the draft',
    (tester) async {
      await withHullDragField(
        tester,
        (h) async {
          GetIt.I
            ..registerSingleton<Logger>(Logger.detached('CreatePerson'))
            ..registerSingleton<PhantomRepositoryPort>(_UnusedPeople());
          final context = tester.element(find.byType(ConstellationBody));
          final copy = L10n.of(context)!;
          unawaited(
            showAddPerson(
              context,
              position: null,
              onImportContacts: (_) async {},
            ),
          );
          await tester.pumpAndSettle();
          final sheet = find.byType(TenturaSheetDismissGuard);
          expect(
            find.descendant(
              of: sheet,
              matching: find.text(copy.constellationTagsSection),
            ),
            findsOneWidget,
          );
          await createBlueTag(
            tester,
            h,
            find.descendant(
              of: sheet,
              matching: find.textContaining(
                RegExp(
                  '^(${RegExp.escape(copy.peopleTagsNewTag)}|Новый тег|Новый|Создать тег)\$',
                ),
              ),
            ),
          );
          final chip = find.widgetWithText(FilterChip, blueTagName);
          expect(tester.widget<FilterChip>(chip).selected, isTrue);
          expect(GetIt.I<PeopleTagsCase>().tags.single.color, 5);
          expect(
            h.membershipBatches,
            isEmpty,
            reason: 'the person is still a draft',
          );
        },
        arranging: false,
        keepWireOpen: true,
        tagResponse: PersonTagWireServer().respond,
      );
    },
  );
}
