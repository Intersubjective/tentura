@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/consts.dart' show kPathComplaint;
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_pattern.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_context_panel.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_filter_bar.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/field_sheet_checks.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';
import '../constellation/fixtures/edge_stroke_recording.dart';

const _owner = Profile(id: 'Umapowner0001', displayName: 'Vadim');
const _otherOwner = Profile(id: 'Umapowner0002', displayName: 'Olga');
const _asker = Profile(id: 'Uviewer000001', displayName: 'Ivan');
const _personId = 'PH000000000012';
const _hideField = 'phantomHide';
const _unhideField = 'phantomUnhide';
const _name = 'Anna K.';
const _borisId = 'PH000000000014';
const _dariaId = 'PH000000000015';
const _missingId = 'PH000000000016';
const _hideLabel = 'Hide from Field';
const _ownerCard = 'Ivan asked you to remove «Anna K.» from your map';
final _now = DateTime.utc(2026, 12);

void main() {
  group('Shared hidden sheet from Field filters', () {
    for (final message in [
      null,
      'Something went wrong. Please try again.',
      'No hidden shared entries',
    ]) {
      testWidgets('shows ${message ?? 'centered progress'} without item rows', (
        tester,
      ) async {
        final pending = Completer<Map<String, dynamic>>();
        await _withSharedHiddenSheet(tester, const Locale('en'), (
          writes,
        ) async {
          if (message != null) {
            if (message == 'No hidden shared entries') {
              pending.complete({'phantomHiddenEntries': <Object>[]});
            } else {
              pending.completeError(StateError('Shared entries unavailable'));
            }
            await _settle(tester);
          }
          expectHiddenSheetState(tester, message);
          if (!pending.isCompleted) pending.complete(_sharedHiddenRows);
          expect(
            sheetPart('FieldHiddenItemsSheetFrame', topBottomSheet),
            findsOneWidget,
          );
        }, load: () => pending.future);
      });
    }
    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'credits owners and restores only the entry chosen with Show again (${locale.languageCode})',
        (tester) async {
          await exerciseHiddenSharedRows(tester, locale: locale);
        },
      );
    }
  });

  group('Attribution on shared Field entries', () {
    testWidgets(
      'the Field shows who added a connected entry and hides only its ties',
      (tester) async {
        final snapshotHiddenStates = <bool>[];
        await _withField(
          tester,
          _asker,
          const Locale('en'),
          (writes, cubit) async {
            expect(_node(_owner.id).hitTestable(), findsOneWidget);
            expect(_node(_otherOwner.id), findsOneWidget);
            for (final id in [_personId, _borisId, _dariaId]) {
              expect(_node('fh:$id'), findsOneWidget);
            }
            expect(_node('fh:$_missingId'), findsNothing);
            final before = _drawnSuggestedTies(tester, cubit);
            expect(
              cubit.graphController.edges
                  .map(_edgeEndpoints)
                  .expand((ids) => ids),
              isNot(contains(_missingId)),
            );

            // Zoom in so the Field can place the name beside the marker.
            final camera = cubit.graphController;
            camera.zoomBy(1 / camera.cameraScale);
            await camera.jumpToNodeId('fh:$_personId');
            await _settle(tester);
            expect(
              find.descendant(
                of: find.byKey(
                  const ValueKey('constellation.label.fh:$_personId'),
                ),
                matching: find.text(_name),
              ),
              findsOneWidget,
            );
            final entry = _node('fh:$_personId');
            expect(entry.hitTestable(), findsOneWidget);
            await tester.tap(entry);
            await _settle(tester);
            _expectSharedPanel('Not on Tentura yet');
            final actionButtons = find.ancestor(
              of: _inSharedPanel(find.byType(Text)),
              matching: find.bySubtype<ButtonStyleButton>(),
            );
            expect(actionButtons, findsNWidgets(2));
            final enabledButton = find.byWidgetPredicate(
              (widget) =>
                  widget is ButtonStyleButton && widget.onPressed != null,
              description: 'enabled action button',
            );
            for (final label in ['Report', _hideLabel]) {
              expect(
                find.ancestor(of: _panelText(label), matching: enabledButton),
                findsOneWidget,
                reason: 'The panel offers "$label"',
              );
            }
            for (final label in [
              'I know $_name too — add to my map',
              'Invite her',
              'Ask Vadim to remove this placeholder',
            ]) {
              expect(_panelText(label), findsNothing);
            }
            expect(_inSharedPanel(find.byType(IconButton)), findsOneWidget);
            expect(_inSharedPanel(find.byTooltip('Close')), findsOneWidget);
            expect(
              _inSharedPanel(
                find.textContaining(
                  RegExp(
                    r'\b(rename|delete|tags?|private note|private avatar|emoji)\b',
                    caseSensitive: false,
                  ),
                  findRichText: true,
                ),
              ),
              findsNothing,
            );
            expect(_inSharedPanel(find.byType(EditableText)), findsNothing);
            final attribution = _panelText('Added by Vadim').evaluate().length;

            expect(writes, isEmpty);
            final hide = _panelText(_hideLabel);
            await tester.ensureVisible(hide);
            await tester.tap(hide);
            await _settle(tester);

            expect(writes, [(field: _hideField, id: _personId)]);
            cubit.selectPhantom(null);
            await tester.runAsync(cubit.refreshAfterPhantomWrite);
            await _settle(tester);
            expect(_node('fh:$_personId'), findsNothing);
            expect(_node(_owner.id), findsOneWidget);
            expect(_node('fh:$_borisId'), findsOneWidget);
            expect(_node('fh:$_dariaId'), findsOneWidget);
            expect(tester.takeException(), isNull);

            final survivingTie = unorderedEquals([_borisId, _dariaId]);
            expect(
              before,
              unorderedEquals([
                unorderedEquals([_owner.id, _personId]),
                survivingTie,
              ]),
              reason: 'Both valid ties draw as dotted edges on the Field',
            );
            expect(_drawnSuggestedTies(tester, cubit), [survivingTie]);
            expect(attribution, 1, reason: 'The panel shows "Added by Vadim"');
          },
          fieldWire: (hidden) {
            snapshotHiddenStates.add(hidden);
            return _connectedEntriesWire(hidden: hidden);
          },
        );
      },
    );

    for (final (count, attribution) in [
      (1, 'Added by Vadim and 1 other'),
      (2, 'Added by Vadim and 2 others'),
    ]) {
      testWidgets('the panel shows "$attribution"', (tester) async {
        await _withField(
          tester,
          _asker,
          const Locale('en'),
          (_, _) async {
            await _tapSharedEntry(tester);
            _expectSharedPanel('Not on Tentura yet');
            expect(_panelText(attribution), findsOneWidget);
          },
          fieldWire: (hidden) =>
              _fieldWire(_asker, hidden: hidden, otherOwnerCount: count),
        );
      });
    }

    testWidgets('the panel credits both visible owners of an entry', (
      tester,
    ) async {
      await _withField(
        tester,
        _asker,
        const Locale('en'),
        (_, _) async {
          await _tapSharedEntry(tester);
          _expectSharedPanel('Not on Tentura yet');
          expect(
            _inSharedPanel(
              find.textContaining(
                RegExp(r'^Added by (?=.*\bVadim\b)(?=.*\bOlga\b)'),
                findRichText: true,
              ),
            ),
            findsOneWidget,
          );
        },
        fieldWire: (hidden) => _fieldWire(
          _asker,
          hidden: hidden,
          visibleOwners: const [_owner, _otherOwner],
        ),
      );
    });

    testWidgets('the Russian phone panel shows the owner and the count', (
      tester,
    ) async {
      await _withField(
        tester,
        _asker,
        const Locale('ru'),
        (_, _) async {
          await _tapSharedEntry(tester);
          _expectSharedPanel('Ещё не в Тентуре');
          expect(tester.takeException(), isNull);
          expect(
            _inSharedPanel(
              find.textContaining(
                RegExp(r'(?=.*\bVadim\b)(?=.*\b2\b)(?=.*[А-Яа-яЁё])'),
                findRichText: true,
              ),
            ),
            findsOneWidget,
          );
        },
        fieldWire: (hidden) =>
            _fieldWire(_asker, hidden: hidden, otherOwnerCount: 2),
      );
    });
  });

  group('Reporting and hiding shared Field entries', () {
    for (final language in ['en', 'ru']) {
      testWidgets(
        'Report opens the complaint for the selected entry in $language',
        (
          tester,
        ) async {
          final navigator = registerFakeAppNavigator();
          final effects = FakeUiEffectPort();
          await _withField(tester, _asker, Locale(language), (writes, _) async {
            await _tapSharedEntry(tester);
            final report = _findPanelAction(
              language,
              language == 'en'
                  ? r'^(Report|Complaint)\b'
                  : '^(Пожаловаться|Жалоба)',
            );
            _expectActionLabelInCatalog(tester, report, language);
            await tester.ensureVisible(report);
            await tester.tap(report);
            await _settle(tester);

            final paths = [
              for (final effect in effects.emitted.whereType<NavigatePush>())
                effect.path,
              for (final intent in navigator.named('openPath'))
                intent.args['path'],
            ];
            expect(paths, ['$kPathComplaint/$_personId']);
            expect(writes, isEmpty);
            expect(tester.takeException(), isNull);
          }, effects: effects);
        },
      );

      testWidgets(
        'Hide refreshes my Field and closes the selected entry in $language',
        (
          tester,
        ) async {
          await _withField(tester, _asker, Locale(language), (
            writes,
            cubit,
          ) async {
            await _tapSharedEntry(tester);
            expect(
              cubit.state.field?.foreignPhantoms.map((entry) => entry.id),
              [_personId],
            );
            final hide = _findPanelAction(
              language,
              language == 'en' ? r'^Hide\b' : '^Скрыть',
            );
            _expectActionLabelInCatalog(tester, hide, language);
            expect(writes, isEmpty);
            await tester.ensureVisible(hide);
            await tester.tap(hide);
            await _settle(tester);

            expect(writes, [(field: _hideField, id: _personId)]);
            expect(cubit.state.loadError, isNull);
            cubit.selectPhantom(null);
            await tester.runAsync(cubit.refreshAfterPhantomWrite);
            await _settle(tester);
            expect(cubit.state.field?.foreignPhantoms, isEmpty);
            expect(_node('fh:$_personId'), findsNothing);
            expect(_node(_owner.id), findsOneWidget);
            expect(tester.takeException(), isNull);
          });
        },
      );
    }
  });

  testWidgets('the Russian phone panel offers only hide and report', (
    tester,
  ) async {
    await _withField(tester, _asker, const Locale('ru'), (_, _) async {
      await _tapSharedEntry(tester);
      _expectSharedPanel('Ещё не в Тентуре');
      expect(_panelText('Пожаловаться'), findsOneWidget);
      expect(_panelText('Скрыть с «Поля»'), findsOneWidget);
      for (final pattern in [
        'добавить на мою карту',
        'Пригласить',
        'Попросить',
      ]) {
        expect(
          _inSharedPanel(
            find.textContaining(
              RegExp(pattern, caseSensitive: false),
              findRichText: true,
            ),
          ),
          findsNothing,
        );
      }
      _expectUserFacingTerms();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('hide and unhide restore the shared entry on my Field', (
    tester,
  ) async {
    await _withField(tester, _asker, const Locale('en'), (writes, cubit) async {
      await _tapSharedEntry(tester);
      await tester.tap(_panelText(_hideLabel));
      await _settle(tester);
      expect(writes, [(field: _hideField, id: _personId)]);
      cubit.selectPhantom(null);
      await tester.runAsync(cubit.refreshAfterPhantomWrite);
      await _settle(tester);
      expect(_node('fh:$_personId'), findsNothing);

      await tester.runAsync(
        () => GetIt.I<PhantomRepositoryPort>().unhideSharedEntry(id: _personId),
      );
      expect(writes, [
        (field: _hideField, id: _personId),
        (field: _unhideField, id: _personId),
      ]);
      await tester.runAsync(cubit.refreshAfterPhantomWrite);
      await _settle(tester);
      expect(_node('fh:$_personId'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  for (final language in ['en', 'ru']) {
    testWidgets(
      'the owner’s card names who asked to remove the entry in $language',
      (tester) async {
        await _withField(tester, _owner, Locale(language), (_, _) async {
          final entry = _node('fh:$_personId');
          expect(entry.hitTestable(), findsOneWidget);
          await tester.tap(entry);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(PhantomContextPanel), findsOneWidget);

          final copy = language == 'en'
              ? RegExp('^${RegExp.escape(_ownerCard)}[.]?\$')
              : RegExp(
                  r'(?=.*Ivan)(?=.*Anna K\.)(?=.*попрос)(?=.*(?:удал|убра))'
                  '(?=.*карт)',
                  caseSensitive: false,
                );
          expect(find.textContaining(copy, findRichText: true), findsOneWidget);
          if (language == 'ru') {
            expect(find.textContaining(_ownerCard), findsNothing);
          }
          _expectUserFacingTerms();
          expect(tester.takeException(), isNull);
        });
      },
    );
  }
}

Finder _inSharedPanel(Finder matching) => find.descendant(
  of: find.byType(SharedPhantomContextPanel),
  matching: matching,
);

Finder _panelText(String label) =>
    _inSharedPanel(find.text(label, findRichText: true));

void _expectSharedPanel(String status) {
  expect(find.byType(SharedPhantomContextPanel), findsOneWidget);
  expect(_panelText(_name), findsOneWidget);
  expect(_panelText(status), findsOneWidget);
  _expectUserFacingTerms();
}

List<String> _edgeEndpoints(EdgeDetails edge) => [
  edge.source.id,
  edge.destination.id,
];

List<List<String>> _drawnSuggestedTies(
  WidgetTester tester,
  ConstellationCubit cubit,
) {
  final graph = tester.widget<GraphView<NodeDetails, EdgeDetails>>(
    find.byType(GraphView<NodeDetails, EdgeDetails>),
  );
  final snapshot = cubit.graphController.renderSnapshot;
  Offset position(NodeDetails node) {
    final point = snapshot.resolvePosition(node.graphNodeId);
    expect(point, isNotNull, reason: 'A drawn tie has two visible endpoints');
    return Offset(point!.x, point.y);
  }

  final ties = <List<String>>[];
  for (final edge in cubit.graphController.edges.where(
    (edge) => edge.pattern == GraphEdgePattern.dotted,
  )) {
    final canvas = RecordingEdgeCanvas();
    graph.edgePainter.paint(
      canvas,
      edge,
      position(edge.source),
      position(edge.destination),
    );
    expect(canvas.lineDraws, 0);
    expect(
      canvas.pathDraws.any((path) => path.contours > 1),
      isTrue,
      reason: 'A suggested tie is a visible stroke with gaps',
    );
    ties.add(_edgeEndpoints(edge));
  }
  return ties;
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

Finder _findPanelAction(String language, String pattern) {
  final panel = find.byType(SharedPhantomContextPanel);
  expect(panel, findsOneWidget);
  expect(
    find.descendant(
      of: panel,
      matching: find.text(
        language == 'en' ? 'Not on Tentura yet' : 'Ещё не в Тентуре',
      ),
    ),
    findsOneWidget,
  );
  _expectUserFacingTerms();

  final label = find.descendant(
    of: panel,
    matching: find.textContaining(RegExp(pattern, caseSensitive: false)),
  );
  expect(label, findsOneWidget);
  return label;
}

void _expectActionLabelInCatalog(
  WidgetTester tester,
  Finder action,
  String language,
) {
  final path = 'l10n/app_$language.arb';
  final text = tester.widget<Text>(action).data;
  expect(text?.trim(), isNotEmpty, reason: 'The $language label is blank');
  final catalog =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final labels = catalog.entries
      .where((entry) => !entry.key.startsWith('@'))
      .map((entry) => entry.value)
      .whereType<String>();
  expect(
    labels,
    contains(text),
    reason: 'The displayed label must come from $path',
  );
  expect(
    labels.where(RegExp('phantom|фантом', caseSensitive: false).hasMatch),
    isEmpty,
    reason: 'Internal entry terminology must stay out of app_$language.arb',
  );
}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

Future<void> _tapSharedEntry(WidgetTester tester) async {
  expect(_node(_owner.id).hitTestable(), findsOneWidget);
  final entry = _node('fh:$_personId');
  expect(
    entry.hitTestable(),
    findsOneWidget,
    reason: 'The Field must render the foreign entry before it can be opened',
  );
  await tester.tap(entry);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void _expectUserFacingTerms() {
  expect(
    find.textContaining(
      RegExp('phantom|фантом', caseSensitive: false),
      findRichText: true,
    ),
    findsNothing,
  );
}

typedef _Write = ({String field, Object? id});

Future<void> _withField(
  WidgetTester tester,
  Profile viewer,
  Locale locale,
  Future<void> Function(List<_Write> writes, ConstellationCubit cubit)
  exercise, {
  FakeUiEffectPort? effects,
  Map<String, dynamic> Function(bool hidden)? fieldWire,
  Future<Map<String, dynamic>> Function()? hiddenEntries,
  Future<Map<String, dynamic>>? unhideReply,
  List<WireSent>? captured,
}) async {
  final seen = captured ?? <WireSent>[];
  final paths = <String>[];
  final writes = <_Write>[];
  await usePhoneSurface(tester);
  await withRemoteWire(
    {},
    seen,
    (remote) async {
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) {
            scope.registerSingleton<PhantomRepositoryPort>(
              PhantomRepository(remote),
            );
            scope.registerSingleton<Logger>(Logger('shared-map-placeholder'));
          },
        );
      final cubit = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: viewer.id,
        now: () => _now,
      ).createCubit(viewer: viewer);
      try {
        await cubit.load().timeout(const Duration(seconds: 5));
        expect(cubit.state.loadError, isNull);
        expect(
          seen.map((call) => call.operationName),
          contains('ConstellationFieldFetch'),
        );

        await pumpConstellationBody(
          tester,
          cubit,
          locale: locale,
          size: kPhoneSurface,
          disableAnimations: true,
          effects: effects,
        );
        await exercise(writes, cubit);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await getIt.popScope();
      }
    },
    requestPaths: paths,
    responseFor: (request) async {
      if (request.operationName == 'PhantomHiddenEntries') {
        if (hiddenEntries != null) return hiddenEntries();
        var hidden = false;
        for (final write in writes) {
          if (write.field == _hideField && write.id == _personId) {
            hidden = true;
          }
          if (write.field == _unhideField && write.id == _personId) {
            hidden = false;
          }
        }
        return {
          'phantomHiddenEntries': hidden
              ? [
                  {
                    '__typename': 'v2_PhantomHiddenEntry',
                    'id': _personId,
                    'displayName': _name,
                    'ownerDisplayName': _owner.displayName,
                  },
                ]
              : <Object>[],
        };
      }
      if (request.operationName == 'ConstellationFieldFetch') {
        var hidden = false;
        for (final write in writes) {
          if (write.field == _hideField && write.id == _personId) {
            hidden = true;
          }
          if (write.field == _unhideField && write.id == _personId) {
            hidden = false;
          }
        }
        return fieldWire?.call(hidden) ?? _fieldWire(viewer, hidden: hidden);
      }
      if (request.operationName == 'PhantomUnhide' && unhideReply != null) {
        return unhideReply;
      }
      return {
        '__typename': 'mutation_root',
        _hideField: true,
        _unhideField: true,
      };
    },
    selectResponse: (query, data) {
      // The hidden-sheet fixture has an explicit, operation-shaped reply and
      // asserts the captured HTTP request directly. The map scenarios still
      // use the selection-aware response and their original write recorder.
      if (unhideReply != null && seen.last.operationName == 'PhantomUnhide') {
        return data;
      }
      final document = parseString(query);
      final operation = document.definitions
          .whereType<OperationDefinitionNode>()
          .single;
      final fragments = {
        for (final fragment
            in document.definitions.whereType<FragmentDefinitionNode>())
          fragment.name.value: fragment.selectionSet,
      };
      if (operation.type == OperationType.mutation) {
        expect(paths.last, '/api/v2/graphql');
        final mutationFields = _fields(
          operation.selectionSet,
          fragments,
        ).where((field) => field.name.value != '__typename');
        for (final field in mutationFields) {
          final id = field.arguments
              .where((arg) => arg.name.value == 'id')
              .singleOrNull
              ?.value;
          writes.add((
            field: field.name.value,
            id: switch (id) {
              VariableNode(:final name) => seen.last.variables[name.value],
              StringValueNode(:final value) => value,
              _ => null,
            },
          ));
        }
      }
      return _select(data, operation.selectionSet, fragments);
    },
  );
}

Map<String, dynamic> _fieldWire(
  Profile viewer, {
  required bool hidden,
  List<Profile> visibleOwners = const [_owner],
  int otherOwnerCount = 0,
  List<Profile> additionalContacts = const [],
}) {
  final ownsEntry = viewer.id == _owner.id;
  final payload = constellationFieldWire(
    now: _now,
    viewerId: viewer.id,
    phantoms: [
      if (ownsEntry)
        constellationPhantomWire(_personId, _name, now: _now)
          ..['ownerId'] = viewer.id
          ..['removalRequested'] = false
          ..['removalRequests'] = [
            {
              '__typename': 'v2_PhantomRemovalRequest',
              'askerId': _asker.id,
              'askerDisplayName': _asker.displayName,
            },
          ],
    ],
    contacts: ownsEntry
        ? {_asker.id: _asker.displayName}
        : {
            for (final owner in [...visibleOwners, ...additionalContacts])
              owner.id: owner.displayName,
          },
  );
  final field = payload['constellationField'] as Map<String, dynamic>;
  field['ties'] = <Object?>[];
  field['foreignPhantoms'] = [
    if (!ownsEntry && !hidden)
      _sharedEntryWire(_personId, _name, visibleOwners, otherOwnerCount),
  ];
  return payload;
}

Map<String, dynamic> _sharedEntryWire(
  String id,
  String name,
  List<Profile> owners, [
  int otherOwnerCount = 0,
]) => {
  '__typename': 'v2_ConstellationForeignPhantom',
  'id': id,
  'displayName': name,
  'attribution': {
    '__typename': 'v2_ConstellationPhantomAttribution',
    'visibleOwners': [
      for (final owner in owners)
        {
          '__typename': 'v2_ConstellationPhantomVisibleOwner',
          'id': owner.id,
          'displayName': owner.displayName,
        },
    ],
    'otherOwnerCount': otherOwnerCount,
  },
};

Map<String, dynamic> _connectedEntriesWire({required bool hidden}) {
  final payload = _fieldWire(
    _asker,
    hidden: hidden,
    additionalContacts: const [_otherOwner],
  );
  final field = payload['constellationField'] as Map<String, dynamic>;
  (field['foreignPhantoms'] as List<Map<String, dynamic>>).addAll([
    _sharedEntryWire(_borisId, 'Boris V.', const [_owner]),
    _sharedEntryWire(_dariaId, 'Daria P.', const [_otherOwner]),
  ]);
  field['ties'] = [
    if (!hidden) _tieWire('T1', _owner.id, _personId),
    _tieWire('T2', _borisId, _dariaId),
    _tieWire('T3', _owner.id, _missingId),
  ];
  return payload;
}

Map<String, dynamic> _tieWire(String id, String from, String to) => {
  '__typename': 'v2_PhantomTie',
  'id': id,
  'fromId': from,
  'toId': to,
  'kind': 'know_each_other',
};

Iterable<FieldNode> _fields(
  SelectionSetNode set,
  Map<String, SelectionSetNode> fragments,
) sync* {
  for (final selection in set.selections) {
    switch (selection) {
      case FieldNode():
        yield selection;
      case InlineFragmentNode(:final selectionSet):
        yield* _fields(selectionSet, fragments);
      case FragmentSpreadNode(:final name):
        yield* _fields(fragments[name.value]!, fragments);
    }
  }
}

// Match GraphQL selection so the witness data reaches Ferry only once its
// operation asks for the new fields.
Map<String, dynamic> _select(
  Map<String, dynamic> data,
  SelectionSetNode set,
  Map<String, SelectionSetNode> fragments,
) {
  Object? selectValue(Object? value, SelectionSetNode? selectionSet) =>
      switch (value) {
        Map<String, dynamic>() when selectionSet != null => _select(
          value,
          selectionSet,
          fragments,
        ),
        List() when selectionSet != null => [
          for (final entry in value)
            if (entry is Map<String, dynamic>)
              _select(entry, selectionSet, fragments)
            else
              entry,
        ],
        _ => value,
      };

  return {
    for (final field in _fields(set, fragments))
      if (data.containsKey(field.name.value))
        field.alias?.value ?? field.name.value: selectValue(
          data[field.name.value],
          field.selectionSet,
        ),
  };
}

const _sharedHiddenRows = {
  'phantomHiddenEntries': [
    {
      '__typename': 'v2_PhantomHiddenEntry',
      'id': _personId,
      'displayName': _name,
      'ownerDisplayName': 'Vadim',
    },
    {
      '__typename': 'v2_PhantomHiddenEntry',
      'id': _borisId,
      'displayName': 'Boris V.',
      'ownerDisplayName': 'Olga',
    },
  ],
};

Future<void> _withSharedHiddenSheet(
  WidgetTester tester,
  Locale locale,
  Future<void> Function(List<_Write>) exercise, {
  Future<Map<String, dynamic>> Function()? load,
  Future<Map<String, dynamic>>? unhideReply,
  List<WireSent>? captured,
  Future<void> Function(WidgetTester, Finder)? tapEntry,
}) async {
  await useFieldSheetPhone(tester);
  var opened = false;
  await _withField(
    tester,
    _asker,
    locale,
    (writes, cubit) async {
      await cubit.refreshHiddenSharedPlaceholderCount();
      unawaited(
        showConstellationFilterSheet(
          tester.element(find.byType(Scaffold).first),
          cubit: cubit,
        ),
      );
      await _settle(tester);
      final entry = find.byKey(
        const Key('constellation.filter.hidden_shared_placeholders'),
      );
      await tester.ensureVisible(entry);
      await _settle(tester);
      opened = true;
      if (tapEntry == null) {
        await tester.tap(entry);
      } else {
        await tapEntry(tester, entry);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.descendant(
          of: topBottomSheet,
          matching: find.text(lookupL10n(locale).sharedPlaceholderHiddenTitle),
        ),
        findsOneWidget,
      );
      await exercise(writes);
    },
    hiddenEntries: () async =>
        opened && load != null ? load() : _sharedHiddenRows,
    unhideReply: unhideReply,
    captured: captured,
  );
}

Future<void> exerciseHiddenSharedRows(
  WidgetTester tester, {
  required Locale locale,
  int rowIndex = 0,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  const names = [_name, 'Boris V.'];
  final selected = names[rowIndex];
  final sibling = names[1 - rowIndex];
  final id = [_personId, _borisId][rowIndex];
  final mutation = Completer<Map<String, dynamic>>();
  final sent = <WireSent>[];
  await _withSharedHiddenSheet(
    tester,
    locale,
    (_) async {
      await _settle(tester);
      final l10n = lookupL10n(locale);
      final cards = find.descendant(
        of: topBottomSheet,
        matching: find.byType(Card),
      );
      expect(cards, findsNWidgets(2));
      final frameCount = sheetPart(
        'FieldHiddenItemsSheetFrame',
        topBottomSheet,
      ).evaluate().length;
      final rowCount = sheetPart(
        'HiddenItemRow',
        topBottomSheet,
      ).evaluate().length;
      final actions = [
        for (final (name, owner) in [(_name, 'Vadim'), ('Boris V.', 'Olga')])
          _sharedRowAction(name, owner, cards, l10n, locale),
      ];
      final tonal = [
        for (final action in actions) hasTonalColors(tester, action),
      ];
      if (locale.languageCode == 'ru') {
        expectSheetBounds(
          tester,
          [
            topBottomSheet,
            find.text(l10n.sharedPlaceholderHiddenTitle),
            cards.first,
            actions.first,
          ],
          kIsWeb
              ? const [
                  Rect.fromLTRB(0, 52.1, 375, 667),
                  Rect.fromLTRB(16, 100.1, 359, 124.1),
                  Rect.fromLTRB(16, 138.1, 359, 234.1),
                  Rect.fromLTRB(188.1, 154.1, 343, 202.1),
                ]
              : const [
                  Rect.fromLTRB(0, 52.1, 375, 667),
                  Rect.fromLTRB(16, 100.1, 359, 148.1),
                  Rect.fromLTRB(16, 162.1, 359, 498.1),
                  Rect.fromLTRB(99, 178.1, 343, 226.1),
                ],
        );
      }
      if (tapAction == null) {
        await tester.tap(actions[rowIndex]);
      } else {
        await tapAction(tester, actions[rowIndex]);
      }
      await tester.pump();
      expect(
        find.descendant(of: topBottomSheet, matching: find.text(selected)),
        findsOneWidget,
      );
      expect(
        sent
            .where((request) => request.operationName == 'PhantomUnhide')
            .single
            .variables,
        {'id': id},
      );
      mutation.complete({'__typename': 'mutation_root', _unhideField: true});
      final removed = find.descendant(
        of: topBottomSheet,
        matching: find.text(selected),
      );
      // The browser's live graph refresh may complete between rendered frames.
      for (
        var frame = 0;
        frame < 20 && removed.evaluate().isNotEmpty;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await _settle(tester);
      expect(
        find.descendant(of: topBottomSheet, matching: find.text(selected)),
        findsNothing,
      );
      expect(
        find.descendant(of: topBottomSheet, matching: find.text(sibling)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(
        [frameCount, rowCount, ...tonal],
        [1, 2, true, true],
        reason: 'One shared frame, one shared row per entry, and tonal actions',
      );
    },
    unhideReply: mutation.future,
    captured: sent,
    tapEntry: tapAction,
  );
}

Finder _sharedRowAction(
  String name,
  String owner,
  Finder cards,
  L10n l10n,
  Locale locale,
) {
  final row = find.ancestor(of: find.text(name), matching: cards);
  expect(
    find.descendant(
      of: row,
      matching: find.text(l10n.sharedPlaceholderAttribution(owner, 0)),
    ),
    findsOneWidget,
  );
  final action = find.descendant(
    of: row,
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  expect(
    find.descendant(
      of: action,
      matching: find.text(
        locale.languageCode == 'en'
            ? 'Show again'
            : l10n.constellationShowAgain,
      ),
    ),
    findsOneWidget,
  );
  return action;
}
