import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Owner');
const _personId = 'Ulinked000001';
const _personName = 'Mira';
const _entryId = 'PH000000000012';

void main() {
  final en = _readArb('en');
  final ru = _readArb('ru');
  // Match a request to remove an entry so the panel can reuse the existing
  // translation or introduce a separate one for linked people.
  final enMark = RegExp(
    r'^(?=.*\b(?:ask\w*|request\w*|want\w*)\b)(?=.*\bremov\w*\b)',
    caseSensitive: false,
  );
  final ruMark = RegExp(
    '^(?=.*(?:прос|запрос|хоч|хот))(?=.*(?:удал|убра))',
    caseSensitive: false,
  );
  final markTranslations = [
    for (final entry in en.entries)
      if (!entry.key.startsWith('@'))
        if (entry.value case final String english when enMark.hasMatch(english))
          if (ru[entry.key] case final String russian
              when ruMark.hasMatch(russian))
            (en: english, ru: russian),
  ];

  for (final (language, copy) in [('en', en), ('ru', ru)]) {
    testWidgets(
      'On a phone, the linked person shows a removal mark only when requested ($language)',
      (tester) async {
        final locale = Locale(language);
        final unlinkLabel = copy['personLinkUnlink'] as String;
        final displayedTranslations = <({String en, String ru})>{};
        await _openLinkedPerson(
          tester,
          locale: locale,
          unlinkLabel: unlinkLabel,
          removalRequested: true,
          checkPanel: (textInPanel) {
            for (final translation in markTranslations) {
              final label = language == 'en' ? translation.en : translation.ru;
              if (textInPanel(label).hitTestable().evaluate().isNotEmpty) {
                displayedTranslations.add(translation);
              }
            }
            expect(
              displayedTranslations,
              isNotEmpty,
              reason:
                  'The linked person shows a removal mark with EN and RU ARB values',
            );
            for (final (en: english, ru: russian) in displayedTranslations) {
              if (language == 'ru') {
                expect(textInPanel(english), findsNothing);
              }
              for (final value in [english, russian]) {
                for (final term in [
                  'phantom',
                  'фантом',
                  'placeholder',
                  'beacon',
                  'merge',
                ]) {
                  expect(
                    value.toLowerCase(),
                    isNot(contains(term)),
                    reason:
                        'Removal mark "$value" must omit the internal term "$term"',
                  );
                }
              }
            }
          },
        );
        await _openLinkedPerson(
          tester,
          locale: locale,
          unlinkLabel: unlinkLabel,
          removalRequested: false,
          checkPanel: (textInPanel) {
            for (final (en: english, ru: russian) in displayedTranslations) {
              expect(textInPanel(english), findsNothing);
              expect(textInPanel(russian), findsNothing);
            }
          },
        );
      },
    );
  }
}

Map<String, dynamic> _readArb(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

Future<void> _openLinkedPerson(
  WidgetTester tester, {
  required Locale locale,
  required String unlinkLabel,
  required bool removalRequested,
  required void Function(Finder Function(String) textInPanel) checkPanel,
}) async {
  final now = DateTime.utc(2026, 11, 30);
  final wire = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    contacts: {_personId: _personName},
    phantoms: [],
  );
  final field = wire['constellationField'] as Map<String, dynamic>;
  final peers = field['peers'] as List<Map<String, dynamic>>;
  peers.single
    ..['mergedPhantomId'] = _entryId
    ..['removalRequested'] = removalRequested;

  final sent = <WireSent>[];
  await withRemoteWire(
    {'ConstellationFieldFetch': wire},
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
        final node = find.byKey(TestIds.key(TestIds.graphNode(_personId)));
        expect(node.hitTestable(), findsOneWidget);
        await tester.tap(node);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final panel = find.byType(GraphPersonContextPanel);
        expect(panel, findsOneWidget);
        Finder textInPanel(String text) => find.descendant(
          of: panel,
          matching: find.text(text, findRichText: true),
        );
        expect(textInPanel(_personName), findsOneWidget);
        expect(
          textInPanel(unlinkLabel).hitTestable(),
          findsOneWidget,
          reason: 'Unlink is usable for the linked entry',
        );
        expect(tester.takeException(), isNull);
        checkPanel(textInPanel);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    selectResponse: _selectPeerRemovalFlag,
  );
}

// Only send the flag when selected on peers, as a GraphQL server would.
Map<String, dynamic> _selectPeerRemovalFlag(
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

  final operation = document.definitions
      .whereType<OperationDefinitionNode>()
      .single;
  final field = fields(operation.selectionSet).singleWhere(
    (node) => node.name.value == 'constellationField',
  );
  final removal = fields(field.selectionSet)
      .where((node) => node.name.value == 'peers')
      .expand((node) => fields(node.selectionSet))
      .where((node) => node.name.value == 'removalRequested')
      .firstOrNull;
  final payload = data['constellationField'] as Map<String, dynamic>;
  return {
    ...data,
    'constellationField': {
      ...payload,
      'peers': [
        for (final peer in payload['peers'] as List<Map<String, dynamic>>)
          {
            for (final entry in peer.entries)
              if (entry.key != 'removalRequested') entry.key: entry.value,
            if (removal != null)
              removal.alias?.value ?? removal.name.value:
                  peer['removalRequested'],
          },
      ],
    },
  };
}
