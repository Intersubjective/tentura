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

void _expectUndoRequest(AccessApp app) {
  expect(app.server.undoRequests, hasLength(1));
  final payload = app.server.undoRequests.single;
  expect(payload['variables'], {'id': _draftId});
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

Future<void> _openUndoConfirmation(WidgetTester tester) async {
  await tapAccessControl(tester, _inRow(_draft, _buttons(_l10nUndo(_en))));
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

Map<String, Object?> _operation(
  int day, {
  required String? name,
  bool undoable = true,
  bool undone = false,
  String tool = 'tentura_request_draft',
}) => {
  '__typename': 'AgentOperation',
  'id': day == 2 ? _draftId : 'c0d92d20-59e7-48f2-a4cf-63940eba950$day',
  'operationId': 'client-replay-key-$day',
  'tool': tool,
  'createdAt': '2026-01-0${day + 2}T12:00:00Z',
  'undoable': undoable,
  'undone': undone,
  'effects': [
    {
      '__typename': 'AgentOperationEffect',
      'entityId': name == null ? _unnamedEntityId : 'V8FjdEMPDQd$day',
      'name': name,
    },
  ],
};
