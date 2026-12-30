// #1046: ConstellationFieldSearchRepository relies on firstLinkResponse — same
// behaviour as other operations (cache-only completes are not authoritative).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/constellation/data/gql/_g/field_search.data.gql.dart';
import 'package:tentura/features/constellation/data/gql/_g/field_search.req.gql.dart';
import 'package:tentura/features/constellation/data/gql/_g/field_search.var.gql.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';

import '../../support/field_journey.dart';
import '../../support/field_search_view.dart';
import '../../support/field_search_wire.dart';

void main() {
  group('Saving a person from wire-backed Field search', () {
    const query = 'Анна Петрова';
    const id = FieldSearchServer.createdPersonId;
    for (final visibleAfterSave in [true, false]) {
      fieldTest(
        visibleAfterSave
            ? 'a saved contact appears after the Field refresh and opens its panel'
            : 'a saved contact absent from the returned Field is not invented',
        (field) async {
          final view = AddPersonSearchView(field.tester, field.app.settle);
          await field.search(query);
          final empty = view.inResults(
            view.copy.constellationFieldSearchNoResults,
          );
          expect(empty, findsOneWidget);
          expect(
            view.inResults(view.copy.constellationFieldSearchNoResultsAdvice),
            findsOneWidget,
          );
          expect(view.invite, findsNothing);
          expect(anySearchRow, findsNothing);
          expect(phantomSearchRows, findsNothing);

          expect(field.server.callsWith(query), isNotEmpty);
          await view.openPerson(query);
          expect(view.query, query);
          expect(field.server.creates, isEmpty);
          expect(field.server.inviteWrites, 0);

          final reads = field.server.fieldReads;
          final searches = field.server.callsWith(query).length;
          await view.press(view.save);
          await field.app.until(
            'the optional invitation step is shown',
            () => find.text(view.copy.personCreateNotNow).evaluate().isNotEmpty,
          );
          await view.press(find.text(view.copy.personCreateNotNow));
          await field.app.until(
            'the open search repeats after the Field read',
            () =>
                field.server.fieldReads > reads &&
                field.server.callsWith(query).length > searches &&
                field.cubit.fieldSearch.isResolved,
          );
          await field.app.settle();
          expect(view.query, query);
          expect(field.server.creates.map((vars) => vars['name']), [query]);
          expect(field.server.inviteWrites, 0);
          if (visibleAfterSave) {
            expect(field.cubit.state.sessionNewOnFieldIds, contains(id));
            expect(empty, findsNothing);
            expect(phantomSearchRow(id), findsOneWidget);
            expect(textsWithin(phantomSearchRow(id)), contains(query));
            await view.press(phantomSearchRow(id));
            expect(
              find
                  .descendant(
                    of: find.byType(PhantomContextPanel),
                    matching: find.text(query),
                  )
                  .hitTestable(),
              findsOneWidget,
            );
          } else {
            expect(empty, findsOneWidget);
            expect(phantomSearchRows, findsNothing);
            expect(
              find.descendant(
                of: AddPersonSearchView.results,
                matching: find.text(query),
              ),
              findsNothing,
            );
          }
        },
        locale: const Locale('ru'),
        arrange: (server) => server
          ..includeCreatedPeople = visibleAfterSave
          ..answer(query, () => searchAnswer(emptyReason: 'noMatches')),
      );
    }
  });

  final request = GFieldSearchReq(
    (b) => b
      ..vars.query = 'ab'
      ..vars.context = 'ctx',
  );

  test('FieldSearch stream accepts Link after Cache', () async {
    final cached = OperationResponse<GFieldSearchData, GFieldSearchVars>(
      operationRequest: request,
      dataSource: DataSource.Cache,
    );
    final network = OperationResponse<GFieldSearchData, GFieldSearchVars>(
      operationRequest: request,
      dataSource: DataSource.Link,
    );
    expect(
      await Stream.fromIterable([cached, network]).firstLinkResponse(
        label: 'FieldSearch',
      ),
      same(network),
    );
  });

  test(
    'FieldSearch cache-only completion throws GraphQLNoDataException',
    () async {
      final cached = OperationResponse<GFieldSearchData, GFieldSearchVars>(
        operationRequest: request,
        dataSource: DataSource.Cache,
      );
      await expectLater(
        Stream.value(cached).firstLinkResponse(label: 'FieldSearch'),
        throwsA(isA<GraphQLNoDataException>()),
      );
    },
  );
}
