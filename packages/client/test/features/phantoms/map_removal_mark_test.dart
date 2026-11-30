import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Owner');
const _personId = 'PH000000000012';
const _englishMark = 'Someone asked to remove it';

void main() {
  for (final language in ['en', 'ru']) {
    testWidgets(
      'Only a person with a removal request shows a mark in $language',
      (tester) async {
        final locale = Locale(language);
        await _expectPanel(tester, locale, removalRequested: false);
        await _expectPanel(tester, locale, removalRequested: true);
      },
    );
  }
}

Future<void> _expectPanel(
  WidgetTester tester,
  Locale locale, {
  required bool removalRequested,
}) async {
  final now = DateTime.utc(2026, 11, 30);
  final sent = <WireSent>[];
  await withRemoteWire(
    {
      'ConstellationFieldFetch': constellationFieldWire(
        now: now,
        viewerId: _viewer.id,
        phantoms: [
          constellationPhantomWire(_personId, 'Mira', now: now)
            ..['removalRequested'] = removalRequested,
        ],
      ),
    },
    sent,
    (remote) async {
      final cubit = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
        now: () => now,
      ).createCubit(viewer: _viewer);
      await cubit.load().timeout(const Duration(seconds: 5));
      expect(cubit.state.loadError, isNull);
      expect(
        sent.map((call) => call.operationName),
        contains('ConstellationFieldFetch'),
      );

      await pumpConstellationBody(
        tester,
        cubit,
        locale: locale,
        size: kPhoneSurface,
        disableAnimations: true,
      );
      try {
        final node = find.byKey(
          TestIds.key(TestIds.graphNode('fh:$_personId')),
        );
        expect(node.hitTestable(), findsOneWidget);
        await tester.tap(node);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final isEnglish = locale.languageCode == 'en';
        final mark = isEnglish
            ? RegExp('^$_englishMark[.]?\$')
            : RegExp(
                '(?=.*(?:попрос|просьб|запрос))(?=.*(?:удал|убра))',
                caseSensitive: false,
              );
        final panel = find.byType(PhantomContextPanel);
        Finder textInPanel(Pattern text) => find.descendant(
          of: panel,
          matching: find.textContaining(text, findRichText: true),
        );

        expect(textInPanel('Mira'), findsOneWidget);
        expect(
          textInPanel(mark),
          removalRequested ? findsOneWidget : findsNothing,
        );
        if (!isEnglish) {
          expect(textInPanel(_englishMark), findsNothing);
        }
        expect(
          textInPanel(RegExp('phantom|фантом', caseSensitive: false)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    selectResponse: _selectRemovalFlag,
  );
}

// A GraphQL server only returns selected fields. Do not give the mapper the
// removal flag if the client's Field operation fails to ask for it.
Map<String, dynamic> _selectRemovalFlag(
  String query,
  Map<String, dynamic> data,
) {
  final document = parseString(query);
  final fragments = {
    for (final fragment
        in document.definitions.whereType<FragmentDefinitionNode>())
      fragment.name.value: fragment.selectionSet,
  };
  Iterable<FieldNode> fields(SelectionSetNode? set) sync* {
    for (final selection in set?.selections ?? const <SelectionNode>[]) {
      switch (selection) {
        case FieldNode():
          yield selection;
        case InlineFragmentNode():
          yield* fields(selection.selectionSet);
        case FragmentSpreadNode():
          yield* fields(fragments[selection.name.value]);
      }
    }
  }

  final root = document.definitions.whereType<OperationDefinitionNode>().single;
  final field = fields(
    root.selectionSet,
  ).singleWhere((node) => node.name.value == 'constellationField');
  final removalField = fields(field.selectionSet)
      .where((node) => node.name.value == 'phantoms')
      .expand((node) => fields(node.selectionSet))
      .where((node) => node.name.value == 'removalRequested')
      .firstOrNull;
  final payload = data['constellationField'] as Map<String, dynamic>;
  return {
    ...data,
    'constellationField': {
      ...payload,
      'phantoms': [
        for (final row
            in (payload['phantoms'] as List).cast<Map<String, dynamic>>())
          {
            for (final entry in row.entries)
              if (entry.key != 'removalRequested') entry.key: entry.value,
            if (removalField != null)
              removalField.alias?.value ?? 'removalRequested':
                  row['removalRequested'],
          },
      ],
    },
  };
}
