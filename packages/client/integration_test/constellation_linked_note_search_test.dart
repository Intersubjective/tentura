import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

final _search = find.byKey(const Key('constellation.app_bar.search'));
final _empty = find.byKey(const Key('constellation.field_search.empty'));

Future<void> _enterQuery(WidgetTester tester, String query) async {
  await tapConstellationControl(tester, _search);
  await tester.enterText(find.byType(TextField).last, query);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Field search opens a linked account using the former entry’s note',
    (
      tester,
    ) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      final fixture = await bootstrapWitnessFixture(
        runId: uniqueRunId('linked-note-search'),
      );
      await loginAs(tester, fixture.aliceEmail);
      final phantoms = GetIt.I<PhantomRepositoryPort>();
      final notes = GetIt.I<PersonNoteRepositoryPort>();
      final userId = fixture.carolUserId;
      final phantomId = await phantoms.create(name: 'Neighbour from Kyiv');
      const savedNote = 'plumber from Kyiv';
      await notes.save(PhantomNoteSubject(phantomId), savedNote);
      await phantoms.link(phantomId: phantomId, userId: userId);

      await openConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);
      final cubit = readConstellationCubit(tester);
      expect(cubit.fieldPeople.map((person) => person.id), contains(userId));
      expect(cubit.state.selectedPersonId, isNull);
      expect(
        cubit.shownField!.phantoms.map((person) => person.id),
        isNot(contains(phantomId)),
      );

      final accountRow = find.byKey(
        Key('constellation.field_search.person.$userId'),
      );
      final phantomRow = find.byKey(
        Key('constellation.field_search.phantom.$phantomId'),
      );
      await _enterQuery(tester, 'plumber');
      await pumpUntil(
        tester,
        () => finderHasMatch(accountRow) || finderHasMatch(_empty),
        label: 'Field search resolved the private note query',
      );
      expect(phantomRow, findsNothing);
      expect(
        accountRow,
        findsOneWidget,
        reason: 'The note matches the account linked to its original entry',
      );
      // Person search deliberately clears its focus after two seconds.
      await tester.tap(accountRow.hitTestable());
      await tester.pump();
      final panel = find.byKey(TestIds.key(TestIds.graphPersonContextPanel));
      await pumpUntilVisible(tester, panel, label: 'the linked account panel');
      expect(cubit.state.selectedPersonId, userId);
      expect(cubit.state.selectedPhantomId, isNull);

      final notesBlock = find.descendant(
        of: panel,
        matching: find.byType(PersonNotesBlock),
      );
      Finder inNotes(Finder matching) =>
          find.descendant(of: notesBlock, matching: matching);
      final carriedNote = inNotes(find.text(savedNote));
      final editors = inNotes(find.byType(EditableText));
      final focusedDraft = inNotes(
        find.byWidgetPredicate(
          (widget) =>
              widget is EditableText &&
              widget.controller.text.isEmpty &&
              widget.focusNode.hasPrimaryFocus,
        ),
      );
      await pumpUntilVisible(tester, carriedNote, label: 'the carried note');
      expect(editors, findsOneWidget);

      final l10n = L10n.of(tester.element(panel))!;
      final addNote = inNotes(find.text(l10n.personNoteAddHint));
      await tapConstellationControl(tester, addNote);
      await pumpUntilVisible(
        tester,
        focusedDraft,
        label: 'the empty account note editor is focused',
      );
      await tester.pump(const Duration(seconds: 2));
      expect(focusedDraft, findsOneWidget);
      expect(editors, findsNWidgets(2));
      expect(carriedNote, findsOneWidget);
    },
  );
}
