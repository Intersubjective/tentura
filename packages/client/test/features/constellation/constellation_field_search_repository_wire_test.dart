// #1046 real-path: FieldSearch maps HTTP JSON; repository uses firstLinkResponse.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_person_search.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/remote_wire_harness.dart';

Map<String, dynamic> _personResponse(
  String id,
  String displayName,
  String handle,
) => {
  '__typename': 'query_root',
  'fieldSearch': {
    '__typename': 'v2_FieldSearchResult',
    'people': [
      {
        '__typename': 'v2_FieldSearchPerson',
        'id': id,
        'displayName': displayName,
        'handle': handle,
      },
    ],
    'requests': <dynamic>[],
    'posts': <dynamic>[],
  },
};

void main() {
  test(
    'FieldSearch repository maps the wire and sends query + context',
    () async {
      final sent = <WireSent>[];
      final paths = <String>[];
      await withRemoteWire(
        {
          'FieldSearch': _personResponse('peer-1', 'Pat', '@pat'),
        },
        sent,
        (remote) async {
          final repo = ConstellationFieldSearchRepository(remote);
          final r = await repo.search(query: 'pa', context: 'ctx-a');
          expect(sent.single.operationName, 'FieldSearch');
          expect(sent.single.variables['query'], 'pa');
          expect(sent.single.variables['context'], 'ctx-a');
          expect(paths.single, endsWith('/api/v2/graphql'));
          expect(r.people.single.id, 'peer-1');
          expect(r.people.single.displayName, 'Pat');
          expect(r.people.single.handle, '@pat');
        },
        requestPaths: paths,
      );
    },
  );

  testWidgets(
    'Map searches only committed text of two characters and opens fresh after Escape',
    (
      tester,
    ) async {
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'FieldSearch': _personResponse(
            'wire-boris',
            'Boris on the wire',
            '@boris',
          ),
        },
        sent,
        (remote) async {
          final cubit = await loadTagLensViewer(
            tagLensHarnessEgo,
            tagLensHarnessField().copyWith(context: 'field-ctx'),
            searchCase: ConstellationFieldSearchCase(
              ConstellationFieldSearchRepository(remote),
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: TenturaResponsiveScope(
                child: BlocProvider<ConstellationCubit>.value(
                  value: cubit,
                  child: const Scaffold(
                    body: ConstellationPersonSearchButton(),
                  ),
                ),
              ),
            ),
          );
          final open = find.byKey(const Key('constellation.app_bar.search'));
          final input = find.byType(EditableText);
          final shortQuery = find.byKey(
            const Key('constellation.field_search.short_query'),
          );
          final hit = find.byKey(
            const Key('constellation.field_search.person.wire-boris'),
          );
          Future<void> waitForDebounce() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pumpAndSettle();
          }

          await tester.tap(open);
          await tester.pumpAndSettle();
          await tester.enterText(input, 'B');
          await waitForDebounce();
          expect(shortQuery, findsOneWidget);
          expect(sent, isEmpty);

          const composing = TextEditingValue(
            text: 'Bo',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 0, end: 2),
          );
          tester.testTextInput.updateEditingValue(composing);
          await waitForDebounce();
          expect(hit, findsNothing);
          expect(sent, isEmpty);

          tester.testTextInput.updateEditingValue(
            composing.copyWith(composing: const TextRange.collapsed(2)),
          );
          await waitForDebounce();
          expect(sent.map((r) => r.operationName), ['FieldSearch']);
          expect(sent.map((r) => r.variables['query']), ['Bo']);
          expect(sent.single.variables['context'], 'field-ctx');
          expect(hit, findsOneWidget);
          expect(
            find.descendant(of: hit, matching: find.text('Boris on the wire')),
            findsOneWidget,
          );
          expect(cubit.state.selectedPersonId, isNull);
          expect(cubit.state.selectedRequestId, isNull);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(input, findsNothing);
          expect(hit, findsNothing);
          await tester.tap(open);
          await waitForDebounce();
          expect(tester.widget<EditableText>(input).controller.text, isEmpty);
          expect(
            find.byKey(const Key('constellation.field_search.prompt')),
            findsOneWidget,
          );
          expect(hit, findsNothing);
          expect(sent.map((r) => r.variables['query']), ['Bo']);
        },
      );
    },
  );
}
