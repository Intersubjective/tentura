// #1046 real-path: FieldSearch maps HTTP JSON; repository uses firstLinkResponse.

// Members of the result are only checked at run time.
// ignore_for_file: avoid_dynamic_calls

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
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
        'reason': 'direct',
      },
    ],
    'requests': <dynamic>[],
    'posts': <dynamic>[],
    'availability': 'ready',
  },
};

/// A typed value that names [wire]: an enum member, or an object whose text
/// does.
Matcher _names(String wire) => predicate<Object?>(
  (value) => value is Enum
      ? value.name == wire
      : '$value'.toLowerCase().contains(wire.toLowerCase()),
  'names $wire',
);

void main() {
  // The result has one member per wire field, named like the field. They are
  // read dynamically, so that this suite compiles before they exist.
  test(
    'FieldSearch repository sends the cursor and maps reasons, quotes, ranges, availability and paging',
    () async {
      final sent = <WireSent>[];
      Map<String, dynamic> response({
        required String availability,
        String? emptyReason,
        String? nextCursor,
        bool hits = true,
      }) => {
        '__typename': 'query_root',
        'fieldSearch': {
          '__typename': 'v2_FieldSearchResult',
          'people': [
            if (hits) ...[
              {
                '__typename': 'v2_FieldSearchPerson',
                'id': 'peer-1',
                'displayName': 'Pat',
                'handle': null,
                'reason': 'wholeQuery',
                'quote': {
                  '__typename': 'v2_FieldSearchQuote',
                  'statementId': 'S-1',
                  'revisionId': 'R-1',
                  'authorId': 'peer-2',
                  'text': 'Pat knows PostgreSQL.',
                  'highlights': [
                    {
                      '__typename': 'v2_FieldSearchHighlight',
                      'start': 10,
                      'end': 20,
                      'kind': 'keyword',
                    },
                  ],
                },
              },
              {
                '__typename': 'v2_FieldSearchPerson',
                'id': 'peer-3',
                'displayName': 'Postgre',
                'handle': null,
                'reason': 'direct',
                'quote': null,
              },
            ],
          ],
          'requests': [
            if (hits)
              {
                '__typename': 'v2_FieldSearchRequest',
                'id': 'request-1',
                'authorId': 'peer-1',
                'title': 'Move it',
                'status': 0,
                'hidden': false,
                'lastActivityAt': '2026-12-19T10:00:00.000Z',
                'reason': 'semantic',
              },
          ],
          'posts': [
            if (hits)
              {
                '__typename': 'v2_FieldSearchPost',
                'id': 'post-1',
                'authorId': 'peer-1',
                'rootExcerpt': 'Checklist',
                'status': 0,
                'hidden': false,
                'lastActivityAt': '2026-12-19T10:00:00.000Z',
                'expiresAt': null,
                'reason': 'keyword',
              },
          ],
          'availability': availability,
          'emptyReason': emptyReason,
          'nextCursor': nextCursor,
        },
      };
      await withRemoteWire(
        const {},
        sent,
        (remote) async {
          final repo = ConstellationFieldSearchRepository(remote);
          final dynamic page = await repo.search(query: 'pg', context: 'ctx');
          expect(sent.single.variables['cursor'], isNull);
          final dynamic matched = page.people.first;
          expect(matched.reason, _names('wholeQuery'));
          expect(matched.quote.authorId, 'peer-2');
          expect(matched.quote.text, 'Pat knows PostgreSQL.');
          expect(matched.quote.highlights.single.start, 10);
          expect(matched.quote.highlights.single.end, 20);
          expect(page.people.last.reason, _names('direct'));
          expect(page.people.last.quote, isNull);
          expect(page.requests.single.reason, _names('semantic'));
          expect(page.posts.single.reason, _names('keyword'));
          expect(page.availability, _names('degraded'));
          expect(page.emptyReason, isNull);
          expect(page.nextCursor, 'opaque/2==');

          final dynamic last =
              await (Function.apply(repo.search, const [], {
                    #query: 'pg',
                    #context: 'ctx',
                    #cursor: 'opaque/2==',
                  })
                  as Future<Object?>);
          expect(sent.last.variables, {
            'query': 'pg',
            'context': 'ctx',
            'cursor': 'opaque/2==',
          });
          expect(last.availability, _names('ready'));
          expect(last.emptyReason, _names('noVisibleStatements'));
          expect(last.nextCursor, isNull);
        },
        responseFor: (request) async => request.variables['cursor'] == null
            ? response(availability: 'degraded', nextCursor: 'opaque/2==')
            : response(
                availability: 'ready',
                emptyReason: 'noVisibleStatements',
                hits: false,
              ),
      );
    },
  );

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
                  child: const ConstellationFieldSearchLayout(
                    child: Scaffold(body: ConstellationPersonSearchButton()),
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
