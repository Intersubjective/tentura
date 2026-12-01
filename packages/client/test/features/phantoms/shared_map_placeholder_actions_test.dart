@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';

const _owner = Profile(id: 'Umapowner0001', displayName: 'Vadim');
const _asker = Profile(id: 'Uviewer000001', displayName: 'Ivan');
const _personId = 'PH000000000012';
const _newId = 'PH000000000013';
const _name = 'Anna K.';
const _ownerCard = 'Ivan asked you to remove «Anna K.» from your map';
final _now = DateTime.utc(2026, 12);

const _actions = [
  (
    behavior: 'adding a shared entry to my map submits the selected id',
    label: 'I know $_name too — add to my map',
    field: 'phantomAddToMyMap',
    result: _newId,
  ),
  (
    behavior: 'inviting from the Field submits the selected shared entry id',
    label: 'Invite her',
    field: 'phantomInviteFromShared',
    result: 'I123456789abc',
  ),
  (
    behavior: 'asking for removal submits the selected shared entry id',
    label: 'Ask Vadim to remove this placeholder',
    field: 'phantomRequestRemoval',
    result: true,
  ),
];

void main() {
  for (final action in _actions) {
    testWidgets(action.behavior, (
      tester,
    ) async {
      await _withField(tester, _asker, const Locale('en'), (
        writes,
      ) async {
        await _tapSharedEntry(tester);
        for (final choice in _actions) {
          expect(find.text(choice.label), findsOneWidget);
        }
        _expectUserFacingTerms();

        expect(writes, isEmpty);
        final control = find.text(action.label);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 5),
        );

        expect(writes, [(field: action.field, id: _personId)]);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets(
    'a phone-width Russian Field shows all three shared entry actions',
    (tester) async {
      await _withField(tester, _asker, const Locale('ru'), (_) async {
        await _tapSharedEntry(tester);

        for (final pattern in [
          r'(?=.*Anna K\.)(?=.*добав)(?=.*карт)',
          'приглас',
          '(?=.*Vadim)(?=.*попрос)(?=.*(?:удал|убра))',
        ]) {
          final action = find.textContaining(
            RegExp(pattern, caseSensitive: false),
            findRichText: true,
          );
          expect(action, findsOneWidget);
        }
        _expectUserFacingTerms();
        expect(tester.takeException(), isNull);
      });
    },
  );

  for (final language in ['en', 'ru']) {
    testWidgets(
      'the owner’s card names who asked to remove the entry in $language',
      (tester) async {
        await _withField(tester, _owner, Locale(language), (_) async {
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
  Future<void> Function(List<_Write> writes) exercise,
) async {
  final seen = <WireSent>[];
  final paths = <String>[];
  final writes = <_Write>[];
  await usePhoneSurface(tester);
  await withRemoteWire(
    {},
    seen,
    (remote) async {
      final getIt = GetIt.I
        ..pushNewScope(
          init: (scope) => scope.registerSingleton<PhantomRepositoryPort>(
            PhantomRepository(remote),
          ),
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
        );
        await exercise(writes);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await getIt.popScope();
      }
    },
    requestPaths: paths,
    responseFor: (request) async =>
        request.operationName == 'ConstellationFieldFetch'
        ? _fieldWire(viewer)
        : {
            '__typename': 'mutation_root',
            for (final action in _actions) action.field: action.result,
          },
    selectResponse: (query, data) {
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

Map<String, dynamic> _fieldWire(Profile viewer) {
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
        : {_owner.id: _owner.displayName},
  );
  final field = payload['constellationField'] as Map<String, dynamic>;
  field['ties'] = <Object?>[];
  field['foreignPhantoms'] = [
    if (!ownsEntry)
      {
        '__typename': 'v2_ConstellationForeignPhantom',
        'id': _personId,
        'displayName': _name,
        'attribution': {
          '__typename': 'v2_ConstellationPhantomAttribution',
          'visibleOwners': [
            {
              '__typename': 'v2_ConstellationPhantomVisibleOwner',
              'id': _owner.id,
              'displayName': _owner.displayName,
            },
          ],
          'otherOwnerCount': 0,
        },
      },
  ];
  return payload;
}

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
