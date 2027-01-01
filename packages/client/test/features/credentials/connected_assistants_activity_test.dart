@TestOn('vm')
@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'connected_assistants_test_support.dart';

const _assistant = 'Claude';
const _activityTitleKey = 'assistantActivityTitle';
const _en = Locale('en');
const _ru = Locale('ru');
const _closed = 'Winter supplies';
const _draft = 'Library books';
const _previous = 'Garden tools';
const _draftId = 'c0d92d20-59e7-48f2-a4cf-63940eba9502';
const _unnamedEntityId = 'V8FjdEMPDQdb';

void main() {
  group('Assistant activity history', () {
    const bike = 'Bike repair';
    for (final (selected, other) in [(bike, _draft), (_draft, bike)]) {
      accessWidgetTest(
        'Undo on $selected sends only its operation ID and leaves $other available',
        (tester, app) async {
          final history = await _openHistory(
            tester,
            app,
            'drafts',
            () => [
              _operation(2, name: bike, operationId: 'prepare-bike'),
              _operation(1, name: _draft, operationId: 'prepare-books'),
            ],
          );
          expect(_sheetText('Show more'), findsNothing);
          _expectRow(_draft, undo: true);
          _expectRow(bike, undo: true);
          expect(_buttons(_l10nUndo(_en)), findsNWidgets(2));
          expect(
            _sheetText(_message(_en, 'assistantActivityUnnamedEffect')),
            findsNothing,
          );

          await _openUndoConfirmation(tester, title: selected);
          expect(app.server.undoRequests, isEmpty);
          await tapAccessControl(tester, _dialogConfirm());
          final key = selected == bike ? 'prepare-bike' : 'prepare-books';
          _expectUndoRequest(app, id: history.ids[key]!);
          _expectRow(selected, statusKey: 'assistantActivityUndone');
          _expectRow(other, undo: true);
        },
      );
    }

    for (final locale in [_en, _ru]) {
      accessWidgetTest(
        'Same-title draft rows and confirmations identify the draft each Undo '
        'affects (${locale.languageCode})',
        (tester, app) async {
          const details = [
            (minute: 42, description: 'Atlases'),
            (minute: 17, description: 'Dictionaries'),
          ];
          final drafts = [
            for (final (index, detail) in details.indexed)
              _operation(
                  2 - index,
                  name: _draft,
                  description: detail.description,
                )
                ..['createdAt'] = DateTime(
                  2026,
                  1,
                  1,
                  12,
                  detail.minute,
                ).toUtc().toIso8601String(),
          ];
          await _startWithActivity(
            tester,
            app,
            locale: locale,
            operations: drafts,
          );
          final l10n = lookupL10n(locale);
          final rows = find.ancestor(
            of: _inSheet(find.textContaining(_draft, findRichText: true)),
            matching: _activityRows,
          );
          expect(rows, findsNWidgets(2));
          expectDiscoveryPhone(tester, rows.first);
          expect(Localizations.localeOf(tester.element(rows.first)), locale);

          Finder undoIn(Finder parent) =>
              _within(parent, _buttons(l10n.assistantActivityUndo));
          final dialog = find.byType(TenturaConfirmDialog);
          final missingDetails = <String>[];
          final expectedRequests = <Map<String, Object?>>[];
          const undoOrder = [1, 0]; // Start with the older (non-first) draft.
          for (final index in undoOrder) {
            // Activity is newest first. Check the identifying text inside
            // the same row whose Undo control is tapped, not elsewhere.
            final row = rows.at(index);
            final detail = details[index];
            final other = details[1 - index];
            void checkDetail(Finder surface, String name) {
              if (!_showsOnlyDraftDetail(surface, detail, other)) {
                missingDetails.add(
                  '$name for 12:${detail.minute} (${detail.description})',
                );
              }
            }

            await tester.ensureVisible(row);
            await settleAccessScreen(tester);
            checkDetail(row, 'row');

            await tapAccessControl(tester, undoIn(row));
            expect(dialog, findsOneWidget);
            checkDetail(dialog, 'confirmation before Cancel');
            expect(app.server.undoRequests, hasLength(expectedRequests.length));
            await tapAccessControl(
              tester,
              _within(dialog, _buttons(l10n.buttonCancel)),
            );
            expect(dialog, findsNothing);
            expect(app.server.undoRequests, hasLength(expectedRequests.length));
            expect(undoIn(row), findsOneWidget);

            await tapAccessControl(tester, undoIn(row));
            expect(dialog, findsOneWidget);
            checkDetail(dialog, 'confirmation before Undo');
            expect(app.server.undoRequests, hasLength(expectedRequests.length));
            await tapAccessControl(tester, undoIn(dialog));
            expect(dialog, findsNothing);

            expectedRequests.add({
              'id': drafts[index]['id'],
              'confirmTrustLoss': false,
            });
            expect(
              app.server.undoRequests.map((payload) => payload['variables']),
              expectedRequests,
            );
            expect(undoIn(row), findsNothing);
            expect(
              _within(
                row,
                find.text(l10n.assistantActivityUndone, findRichText: true),
              ),
              findsOneWidget,
            );
            if (index == undoOrder.first) {
              expect(undoIn(rows.at(1 - index)), findsOneWidget);
            }
          }

          // Defer this assertion so the baseline also exercises both ID
          // bindings and the no-mutation Cancel path before failing on copy.
          expect(
            missingDetails,
            isEmpty,
            reason:
                'Each surface must show its own time or description '
                'snippet, without showing the other draft’s detail.',
          );
        },
      );
    }

    for (final locale in [_en, _ru]) {
      accessWidgetTest(
        'Same-minute drafts with the same title are distinguishable in '
        'activity and Undo (${locale.languageCode})',
        (tester, app) async {
          const seconds = [36, 12]; // Newest first, as returned by the API.
          final drafts = [
            for (final (index, second) in seconds.indexed)
              _operation(2 - index, name: _draft)
                ..['createdAt'] = DateTime(
                  2026,
                  1,
                  1,
                  10,
                  42,
                  second,
                ).toUtc().toIso8601String(),
          ];
          await _startWithActivity(
            tester,
            app,
            locale: locale,
            operations: drafts,
          );
          final rows = find.ancestor(
            of: _inSheet(find.textContaining(_draft, findRichText: true)),
            matching: _activityRows,
          );
          expect(rows, findsNWidgets(2));
          expectDiscoveryPhone(tester, rows.first);
          expect(Localizations.localeOf(tester.element(rows.first)), locale);

          final l10n = lookupL10n(locale);
          final dialog = find.byType(TenturaConfirmDialog);
          Finder undoIn(Finder surface) =>
              _within(surface, _buttons(l10n.assistantActivityUndo));

          String readableCopy(Finder surface) =>
              _within(
                    surface,
                    find.byType(RichText),
                  )
                  .evaluate()
                  .map((element) => element.renderObject)
                  .whereType<RenderParagraph>()
                  .where((paragraph) => !paragraph.didExceedMaxLines)
                  .map(
                    (paragraph) => paragraph.text.toPlainText(
                      includeSemanticsLabels: false,
                      includePlaceholders: false,
                    ),
                  )
                  .join(' ')
                  .replaceAll(RegExp(r'\s+'), ' ')
                  .trim();

          // Compare the rows while both operations are still undoable, so a
          // status change from this test cannot count as a distinguishing cue.
          final rowCopy = <String>[];
          for (final row in [rows.first, rows.last]) {
            await tester.ensureVisible(row);
            await settleAccessScreen(tester);
            expect(undoIn(row), findsOneWidget);
            final copy = readableCopy(row);
            expect(copy, contains(_draft));
            rowCopy.add(copy);
          }

          // Capture both confirmations before performing either mutation.
          final confirmationCopy = <String>[];
          const undoOrder = [1, 0];
          for (final index in undoOrder) {
            await tapAccessControl(tester, undoIn(rows.at(index)));
            expect(dialog, findsOneWidget);
            final copy = readableCopy(dialog);
            expect(copy, isNotEmpty);
            confirmationCopy.add(copy);
            await tapAccessControl(
              tester,
              _within(dialog, _buttons(l10n.buttonCancel)),
            );
            expect(dialog, findsNothing);
            expect(app.server.undoRequests, isEmpty);
          }

          final expectedVariables = <Map<String, Object?>>[];
          for (final index in undoOrder) {
            final row = rows.at(index);
            await tapAccessControl(tester, undoIn(row));
            expect(dialog, findsOneWidget);
            expect(
              app.server.undoRequests,
              hasLength(expectedVariables.length),
            );
            await tapAccessControl(tester, undoIn(dialog));
            expect(dialog, findsNothing);

            expectedVariables.add({
              'id': drafts[index]['id'],
              'confirmTrustLoss': false,
            });
            expect(
              app.server.undoRequests.map((payload) => payload['variables']),
              expectedVariables,
            );
            expect(undoIn(row), findsNothing);
            expect(
              _within(
                row,
                find.text(l10n.assistantActivityUndone, findRichText: true),
              ),
              findsOneWidget,
            );
            if (index == 1) expect(undoIn(rows.first), findsOneWidget);
          }

          final duplicateCopy = {
            if (rowCopy.first == rowCopy.last) 'activity rows': rowCopy.first,
            if (confirmationCopy.first == confirmationCopy.last)
              'Undo confirmations': confirmationCopy.first,
          };
          expect(
            duplicateCopy,
            isEmpty,
            reason:
                'The owner must be able to tell the two drafts apart from '
                'the displayed copy on each surface.',
          );
        },
      );
    }

    accessWidgetTest(
      'Show more appends the oldest row and lets the owner undo it',
      (tester, app) async {
        const oldestTitle = 'Move the donated books';
        final history = await _openHistory(
          tester,
          app,
          'history',
          () => [
            for (var i = 51; i > 1; i--) _contactUpdate(i),
            _operation(1, name: oldestTitle, operationId: 'prepare-books'),
          ],
        );

        double expectFirstPage() {
          var bottom = double.negativeInfinity;
          for (var i = 51; i > 1; i--) {
            final title = _sheetText('Contact $i');
            expect(title, findsOneWidget);
            expect(tester.getTopLeft(title).dy, greaterThan(bottom));
            bottom = tester.getBottomLeft(title).dy;
          }
          return bottom;
        }

        final bottom = expectFirstPage();
        expect(_sheetText(oldestTitle), findsNothing);
        expect(app.server.activityReads, hasLength(1));
        final more = _sheetText('Show more');
        expect(more, findsOneWidget);
        expect(tester.getTopLeft(more).dy, greaterThan(bottom));
        await tapAccessControl(tester, more);
        expect(app.server.activityReads, hasLength(2));
        expect(app.server.activityReads.last, {
          'grantId': history.grant,
          'cursor': history.cursor,
        });
        _expectRow(oldestTitle, undo: true);
        expect(
          tester.getTopLeft(_sheetText(oldestTitle)).dy,
          greaterThan(expectFirstPage()),
        );
        expect(more, findsNothing);

        await _openUndoConfirmation(tester, title: oldestTitle);
        expect(app.server.undoRequests, isEmpty);
        await tapAccessControl(tester, _dialogConfirm());
        _expectUndoRequest(app, id: history.ids['prepare-books']!);
        _expectRow(oldestTitle, statusKey: 'assistantActivityUndone');
        expect(more, findsNothing);
      },
    );

    for (final locale in [_en, _ru]) {
      accessWidgetTest(
        'a removed contact has its own localized label in ${locale.languageCode} on a complete page',
        (tester, app) async {
          await _startWithActivity(
            tester,
            app,
            locale: locale,
            operations: [
              _contactUpdate(50, removed: true),
              for (var i = 49; i > 0; i--) _contactUpdate(i),
            ],
          );
          expectDiscoveryPhone(tester, _inSheet(find.byType(TextField)));
          expect(_sheetText('Contact 49'), findsOneWidget);
          // A full first page need not have a successor.
          expect(_sheetText('Show more'), findsNothing);
          expect(
            _sheetText(_message(locale, 'assistantActivityUnnamedEffect')),
            findsNothing,
          );
          const english = 'A removed person';
          final label = _message(locale, 'assistantActivityRemovedPerson');
          if (locale == _en) {
            expect(label, english);
          } else {
            expect(label, 'Удалённый человек');
            expect(_sheetText(english), findsNothing);
          }
          final text = _sheetText(label);
          expect(text, findsOneWidget);
          await tester.ensureVisible(text);
          await settleAccessScreen(tester);
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
          );
        },
      );
    }
  });

  accessMalformedResponseWidgetTest(
    'Settings reports a malformed account response before assistant activity can close without pending request timers',
    (tester, app) async {
      final l10n = lookupL10n(_en);
      app.server.activityByGrant[grantId] = [];
      await app.start(
        path: kPathSettings,
        grants: [assistantGrant()],
      );
      final errorShown = find
          .byType(SnackBar)
          .hitTestable()
          .evaluate()
          .isNotEmpty;
      // Clear any error bar only after observing it, so it cannot cover the
      // controls used to open assistant activity.
      final access = find.widgetWithText(
        TenturaMenuTile,
        l10n.signInsAndAccess,
      );
      ScaffoldMessenger.of(tester.element(access)).removeCurrentSnackBar();
      await tester.pump();
      await tapAccessControl(tester, access);
      await _openSheet(tester, l10n);
      expect(
        app.server.activityReads,
        contains(containsPair('grantId', grantId)),
      );
      expect(
        _sheetText(_message(_en, 'assistantActivityEmpty')),
        findsOneWidget,
      );
      final sheetContext = tester.element(
        _sheetText(l10n.assistantGrantRevoke),
      );
      expect(await Navigator.of(sheetContext).maybePop(), isTrue);
      await settleAccessScreen(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(CredentialsScreen), findsOneWidget);
      return errorShown;
    },
  );

  accessWidgetTest(
    'Settings opens the selected assistant’s newest-first activity in its existing grant sheet',
    (tester, app) async {
      const otherGrantId = 'c0d92d20-59e7-48f2-a4cf-63940eba9509';
      const otherEffect = 'Another assistant’s draft';
      app.server.activityByGrant
        ..[grantId] = _activity()
        ..[otherGrantId] = [_operation(4, name: otherEffect)];
      await app.start(
        path: kPathSettings,
        grants: [
          assistantGrant(id: otherGrantId, name: 'Another assistant'),
          assistantGrant(),
        ],
      );
      final l10n = lookupL10n(_en);
      await tapAccessControl(
        tester,
        find.widgetWithText(TenturaMenuTile, l10n.signInsAndAccess),
      );
      expect(find.byType(CredentialsScreen), findsOneWidget);
      expect(accessSectionHeading(l10n.connectedAssistants), findsOneWidget);
      final pages = app.router.stackData.map((route) => route.name).toList();
      await _openSheet(tester, l10n);
      expect(app.router.stackData.map((route) => route.name), pages);
      final sheet = ModalRoute.of(
        tester.element(_inSheet(find.byType(TextField))),
      );
      expect(sheet, isA<PopupRoute<void>>());
      expect(sheet!.isCurrent, isTrue);

      expect(
        app.server.activityReads,
        contains(containsPair('grantId', grantId)),
      );
      final labels = [
        _inSheet(accessSectionHeading(_message(_en, _activityTitleKey))),
        for (final name in [_closed, _draft, _previous]) _sheetText(name),
      ];
      double? lastY;
      for (final label in labels) {
        expect(label, findsOneWidget);
        expect(ModalRoute.of(tester.element(label)), same(sheet));
        final y = tester.getTopLeft(label).dy;
        if (lastY != null) expect(y, greaterThan(lastY));
        lastY = y;
      }
      expect(_sheetText(otherEffect), findsNothing);
    },
  );

  accessWidgetTest(
    'only reversible activity offers Undo and the other rows explain their state',
    (tester, app) async {
      await _startWithActivity(tester, app);
      expect(_buttons(_l10nUndo(_en)), findsOneWidget);
      _expectRow(_draft, undo: true);
      _expectRow(_closed, statusKey: 'assistantActivityCannotUndo');
      // The server retains undoable=true for an already undone operation.
      _expectRow(_previous, statusKey: 'assistantActivityUndone');
    },
  );

  accessWidgetTest(
    'Russian activity actions and status labels fit on a 375 × 667 screen',
    (tester, app) async {
      await _startWithActivity(tester, app, locale: _ru);
      final sheetContext = tester.element(_inSheet(find.byType(TextField)));
      expect(MediaQuery.sizeOf(sheetContext), const Size(375, 667));
      expect(Localizations.localeOf(sheetContext), _ru);
      expect(_buttons(_l10nUndo(_ru)), findsOneWidget);
      final l10n = lookupL10n(_ru);
      final activityLabels = [
        _rowCopy(_closed, 'assistantActivityCannotUndo', _ru),
        _inRow(_draft, find.text(_l10nUndo(_ru), findRichText: true)),
        _rowCopy(_previous, 'assistantActivityUndone', _ru),
      ];
      final budget = _inSheet(find.byType(TextField));
      final requiredLabels = [
        ...activityLabels,
        budget,
        _sheetText(l10n.assistantGrantRevoke),
      ];
      final scrollable = find.ancestor(
        of: budget,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
          description: 'the grant detail sheet’s vertical scrollable',
        ),
      );
      expect(scrollable, findsOneWidget);
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(position.minScrollExtent));
      position.jumpTo(position.minScrollExtent);
      final seen = <Finder>{};
      for (var step = 0; step < 30; step++) {
        await settleAccessScreen(tester);
        for (final label in requiredLabels) {
          if (label.hitTestable().evaluate().isEmpty) continue;
          expect(label.hitTestable(), findsOneWidget);
          seen.add(label);
          if (label == budget) {
            // The input decorator paints its label, but the field handles taps.
            final budgetLabel = _within(
              budget,
              find.text(l10n.assistantGrantDailyBudget, findRichText: true),
            );
            expect(budgetLabel, findsOneWidget);
            expect(
              tester
                  .getRect(scrollable)
                  .contains(tester.getCenter(budgetLabel)),
              isTrue,
            );
          } else if (activityLabels.contains(label)) {
            expect(
              tester
                  .renderObject<RenderParagraph>(label.hitTestable())
                  .didExceedMaxLines,
              isFalse,
            );
          }
        }
        if (position.extentAfter < 1) break;
        await tester.drag(scrollable, const Offset(0, -120));
      }
      expect(position.extentAfter, lessThan(1), reason: 'reach the sheet end');
      expect(seen, unorderedEquals(requiredLabels));
      expect(tester.takeException(), isNull);
    },
  );

  accessWidgetTest(
    'cancelling the undo confirmation leaves the operation available and sends no mutation',
    (tester, app) async {
      await _startWithActivity(tester, app);
      await _openUndoConfirmation(tester);
      expect(app.server.undoRequests, isEmpty);
      await tapAccessControl(tester, _dialogCancel());

      expect(find.byType(TenturaConfirmDialog), findsNothing);
      expect(app.server.undoRequests, isEmpty);
      _expectRow(_draft, undo: true);
    },
  );

  accessWidgetTest(
    'confirming undo sends the activity row ID and only marks that row undone',
    (tester, app) async {
      await _startWithActivity(tester, app);
      await _openUndoConfirmation(tester);
      expect(app.server.undoRequests, isEmpty);
      await tapAccessControl(tester, _dialogConfirm());

      _expectUndoRequest(app);
      expect(find.byType(TenturaConfirmDialog), findsNothing);
      _expectRow(_draft, statusKey: 'assistantActivityUndone');
      _expectRow(_closed, statusKey: 'assistantActivityCannotUndo');
      _expectRow(_previous, statusKey: 'assistantActivityUndone');
      expect(_buttons(_l10nUndo(_en)), findsNothing);
    },
  );

  accessWidgetTest(
    'a rejected undo shows a snackbar and lets the owner try again',
    (tester, app) async {
      app.server.rejectUndo = true;
      await _startWithActivity(tester, app);
      await _openUndoConfirmation(tester);
      expect(find.byType(SnackBar), findsNothing);
      await tapAccessControl(tester, _dialogConfirm());

      _expectUndoRequest(app);
      expect(find.byType(TenturaConfirmDialog), findsNothing);
      expect(find.byType(SnackBar).hitTestable(), findsOneWidget);
      _expectRow(_draft, undo: true);
    },
  );

  for (final locale in [_en, _ru]) {
    accessWidgetTest(
      'an empty activity page shows the empty state in ${locale.languageCode}',
      (tester, app) async {
        await _startWithActivity(tester, app, locale: locale, operations: []);
        expect(app.server.activityReads, isNotEmpty);
        expect(
          _sheetText(_message(locale, 'assistantActivityEmpty')),
          findsOneWidget,
        );
        expect(_buttons(_l10nUndo(locale)), findsNothing);
        for (final key in [
          'assistantActivityCannotUndo',
          'assistantActivityUndone',
          'assistantActivityUnnamedEffect',
        ]) {
          expect(_sheetText(_message(locale, key)), findsNothing);
        }
      },
    );
  }

  accessWidgetTest(
    'an unnamed effect displays a generic label instead of exposing its entity ID',
    (tester, app) async {
      await _startWithActivity(
        tester,
        app,
        operations: [
          _operation(2, name: null),
        ],
      );
      expect(app.server.activityReads, isNotEmpty);
      final label = _message(_en, 'assistantActivityUnnamedEffect');
      expect(_sheetText(label), findsOneWidget);
      expect(
        find.textContaining(_unnamedEntityId, findRichText: true),
        findsNothing,
      );
    },
  );

  test(
    'activity copy is translated formally and the change reuses widgets',
    () async {
      final en = _catalog(_en);
      final ru = _catalog(_ru);
      // The rollout check supplies the bead's fixed comparison ref. Routine
      // tests still check the activity catalog without diffing unrelated work.
      final base = Platform.environment['ALLOY_GATE_BASE'];
      final keys = <String>{
        _activityTitleKey,
        'assistantActivityCannotUndo',
        'assistantActivityUndone',
        'assistantActivityEmpty',
        'assistantActivityUnnamedEffect',
        ...{
          ...en.keys,
          ...ru.keys,
        }.where((key) => key.startsWith('assistantActivity')),
      };
      if (base != null && base.isNotEmpty) {
        await _runRepoCheck('python3', [
          'scripts/new_widgets_report.py',
          '--forbid-additions',
          // A release diff can include unrelated work in other features.
          '--feature',
          'credentials',
          base,
        ]);
        for (final (locale, current) in [(_en, en), (_ru, ru)]) {
          final before = await _runRepoCheck('git', [
            'show',
            '$base:packages/client/l10n/app_${locale.languageCode}.arb',
          ]);
          final baseline = _decodeCatalog(before);
          keys.addAll(current.keys.where((key) => !baseline.containsKey(key)));
        }
      }

      final informal = RegExp(
        r'(?<![а-яё])(?:ты|тебя|тебе|тобой|тобою|тво(?:й|я|е|ё|и|его|ей|ему|им|ю|их|ими|ём|ем))(?![а-яё])',
        caseSensitive: false,
      );
      final generatedRu = File('lib/ui/l10n/l10n_ru.dart').readAsStringSync();
      for (final key in keys) {
        _requiredCopy(en, _en, key);
        final russian = _requiredCopy(ru, _ru, key);
        expect(
          informal.hasMatch(russian),
          isFalse,
          reason: 'Formal Russian for $key: $russian',
        );
        expect(
          generatedRu,
          matches(
            RegExp(
              r'^  String (?:get )?' + RegExp.escape(key) + r'(?=\s|\()',
              multiLine: true,
            ),
          ),
          reason: 'Generated Russian translation for $key',
        );
      }
    },
  );
}

Future<String> _runRepoCheck(String command, List<String> args) async {
  final result = await Process.run(command, args, workingDirectory: '../..');
  expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  return result.stdout as String;
}

void _expectUndoRequest(AccessApp app, {String id = _draftId}) {
  expect(app.server.undoRequests, hasLength(1));
  final payload = app.server.undoRequests.single;
  expect(payload['operationName'], 'AgentOperationUndo');
  expect(payload['variables'], {'id': id, 'confirmTrustLoss': false});
  final operation =
      parseString(
        payload['query'] as String,
      ).definitions.whereType<OperationDefinitionNode>().singleWhere(
        (definition) => definition.name?.value == payload['operationName'],
      );
  expect(operation.type, OperationType.mutation);
  expect(
    operation.selectionSet.selections
        .whereType<FieldNode>()
        .map((field) => field.name.value)
        .where((name) => name != '__typename'),
    ['agentOperationUndo'],
  );
}

// The combined check feeds these tests the actual server pages. Standalone
// Flutter CI uses the same scenarios without starting a PostgreSQL service.
Future<({String grant, String? cursor, Map<String, String> ids})> _openHistory(
  WidgetTester tester,
  AccessApp app,
  String scenario,
  List<Map<String, Object?>> Function() standalone,
) async {
  const directory = String.fromEnvironment('ACTIVITY_CAPTURE');
  var grant = grantId;
  final operations = <Map<String, Object?>>[];
  String? cursor;
  if (directory.isEmpty) {
    operations.addAll(standalone());
    if (operations.length > 50) cursor = GrantServer.activityCursor;
  } else {
    final capture =
        jsonDecode(File('$directory/$scenario.json').readAsStringSync())
            as Map<String, dynamic>;
    grant = capture['grantId'] as String;
    final pages = (capture['pages'] as List).cast<Map<String, dynamic>>();
    String? after;
    for (final page in pages) {
      app.server.capturedPages[after] = page;
      operations.addAll((page['items'] as List).cast<Map<String, Object?>>());
      after = page['nextCursor'] as String?;
    }
    cursor = pages.first['nextCursor'] as String?;
  }
  app.server.activityByGrant[grant] = operations;
  await app.start(grants: [assistantGrant(id: grant)]);
  await _openSheet(tester, lookupL10n(_en));
  return (
    grant: grant,
    cursor: cursor,
    ids: {
      for (final row in operations)
        row['operationId']! as String: row['id']! as String,
    },
  );
}

Future<void> _startWithActivity(
  WidgetTester tester,
  AccessApp app, {
  Locale locale = _en,
  List<Map<String, Object?>>? operations,
}) async {
  app.server.activityByGrant[grantId] = operations ?? _activity();
  await app.start(locale: locale, grants: [assistantGrant()]);
  await _openSheet(tester, lookupL10n(locale));
}

Future<void> _openSheet(WidgetTester tester, L10n l10n) async {
  await tapAccessControl(
    tester,
    find.widgetWithText(TenturaMenuTile, _assistant),
  );
  expect(_inSheet(find.byType(TextField)), findsOneWidget);
  expect(_sheetText(l10n.assistantGrantRevoke), findsOneWidget);
}

Future<void> _openUndoConfirmation(
  WidgetTester tester, {
  String title = _draft,
}) async {
  await tapAccessControl(tester, _inRow(title, _buttons(_l10nUndo(_en))));
  expect(find.byType(TenturaConfirmDialog), findsOneWidget);
}

Finder _dialogCancel() => _within(
  find.byType(TenturaConfirmDialog),
  _buttons(lookupL10n(_en).buttonCancel),
);

Finder _dialogConfirm() => _within(
  find.byType(TenturaConfirmDialog),
  find.byWidgetPredicate(
    (widget) =>
        widget is ButtonStyleButton &&
        !(widget.child is Text &&
            (widget.child! as Text).data == lookupL10n(_en).buttonCancel),
    description: 'the confirmation action other than Cancel',
  ),
);

Finder _within(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _inSheet(Finder child) => _within(find.byType(BottomSheet), child);

Finder _sheetText(String text) => _inSheet(find.text(text, findRichText: true));

Finder get _activityRows => find.byWidgetPredicate(
  (widget) => widget is TenturaListRow || widget is ListTile,
  description: 'an existing list row',
);

Finder _inRow(String name, Finder child) => _within(
  find.ancestor(of: _sheetText(name), matching: _activityRows),
  child,
);

Finder _buttons(String label) => find.ancestor(
  of: find.text(label, findRichText: true),
  matching: find.bySubtype<ButtonStyleButton>(),
);

Finder _rowCopy(String name, String key, Locale locale) =>
    _inRow(name, find.text(_message(locale, key), findRichText: true));

void _expectRow(String name, {bool undo = false, String? statusKey}) {
  expect(_sheetText(name), findsOneWidget);
  final action = _inRow(name, _buttons(_l10nUndo(_en)));
  expect(action, undo ? findsOneWidget : findsNothing);
  if (undo)
    expect(
      action.evaluate().single.widget,
      isA<ButtonStyleButton>().having(
        (button) => button.enabled,
        'enabled',
        isTrue,
      ),
    );
  for (final key in [
    'assistantActivityCannotUndo',
    'assistantActivityUndone',
  ]) {
    expect(
      _rowCopy(name, key, _en),
      key == statusKey ? findsOneWidget : findsNothing,
    );
  }
}

typedef _DraftDetail = ({int minute, String description});

bool _showsOnlyDraftDetail(
  Finder surface,
  _DraftDetail selected,
  _DraftDetail other,
) {
  // The drafts were made in the same local hour. Match the clock reading
  // without prescribing the surrounding copy, date pattern or AM/PM.
  Finder cue(_DraftDetail detail) => _within(
    surface,
    find.textContaining(
      RegExp(
        '12[:.]${detail.minute}(?![0-9])|${RegExp.escape(detail.description)}',
      ),
      findRichText: true,
    ),
  );

  return cue(other).evaluate().isEmpty &&
      cue(selected).hitTestable().evaluate().any((element) {
        final paragraph = element.renderObject;
        return paragraph is RenderParagraph && !paragraph.didExceedMaxLines;
      });
}

String _l10nUndo(Locale locale) => lookupL10n(locale).constellationUndo;

// Read new messages by catalog key until the feature adds the generated L10n
// getters. The widget assertions follow the localized value, not fixed copy.
String _message(Locale locale, String key) =>
    _requiredCopy(_catalog(locale), locale, key);

Map<String, dynamic> _catalog(Locale locale) => _decodeCatalog(
  File('l10n/app_${locale.languageCode}.arb').readAsStringSync(),
);

Map<String, dynamic> _decodeCatalog(String source) => {
  for (final entry in (jsonDecode(source) as Map<String, dynamic>).entries)
    if (!entry.key.startsWith('@')) entry.key: entry.value,
};

String _requiredCopy(Map<String, dynamic> catalog, Locale locale, String key) {
  final message = catalog[key];
  expect(
    message,
    isA<String>().having((text) => text.trim(), 'copy', isNotEmpty),
    reason: '${locale.languageCode} must translate $key',
  );
  return message as String;
}

List<Map<String, Object?>> _activity() => [
  _operation(3, name: _closed, undoable: false, tool: 'tentura_request_close'),
  _operation(2, name: _draft),
  _operation(1, name: _previous, undone: true),
];

Map<String, Object?> _contactUpdate(int index, {bool removed = false}) =>
    _operation(
      index,
      name: removed ? null : 'Contact $index',
      tool: 'tentura_person_update',
      undoable: false,
      removed: removed,
    );

Map<String, Object?> _operation(
  int index, {
  required String? name,
  String? description,
  String? operationId,
  bool undoable = true,
  bool undone = false,
  bool removed = false,
  String tool = 'tentura_request_draft',
}) => {
  '__typename': 'AgentOperation',
  'id': 'c0d92d20-59e7-48f2-a4cf-63940eba95${index.toString().padLeft(2, '0')}',
  'operationId': operationId ?? 'client-replay-key-$index',
  'tool': tool,
  'createdAt': DateTime.utc(2026, 1, 1, 12, index).toIso8601String(),
  'undoable': undoable,
  'undone': undone,
  'effects': [
    {
      '__typename': 'AgentOperationEffect',
      'entityId': name == null
          ? _unnamedEntityId
          : '${tool == 'tentura_person_update' ? 'P' : 'B'}8FjdEMPDQd$index',
      'removed': removed,
      'name': name,
      if (description != null) 'description': description,
    },
  ],
};
