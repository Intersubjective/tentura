import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_search_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_person_search.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/date_format.dart';

import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

const _unloadedAuthorId = 'Uoutside0001';
const _activityAt = '2026-10-24T12:00:00Z';

void main() {
  for (final isPost in [false, true]) {
    final kind = isPost ? 'Post' : 'Request';
    final rowKind = kind.toLowerCase();
    final locale = Locale(isPost ? 'ru' : 'en');
    final query = isPost ? 'Инструменты' : 'Tools';
    final unloadedTitle = isPost ? 'Инструменты в аренду' : 'Tools to lend';
    final namedTitle = isPost ? 'Инструменты в подарок' : 'Tools to borrow';

    testWidgets(
      'Field search shows the $kind without exposing an unloaded author ID',
      (tester) async {
        if (isPost) await usePhoneSurface(tester);

        Map<String, dynamic> hit({
          required String id,
          required String authorId,
          required String title,
          required int status,
          required bool hidden,
        }) => {
          '__typename': 'v2_FieldSearch$kind',
          'id': id,
          'authorId': authorId,
          if (isPost) 'rootExcerpt': title else 'title': title,
          'status': status,
          'hidden': hidden,
          'lastActivityAt': _activityAt,
          if (isPost) 'expiresAt': null,
          'reason': 'direct',
        };

        final hits = [
          hit(
            id: 'outside-hit',
            authorId: _unloadedAuthorId,
            title: unloadedTitle,
            status: 0,
            hidden: isPost,
          ),
          hit(
            id: 'named-hit',
            authorId: 'ann',
            title: namedTitle,
            status: 6,
            hidden: false,
          ),
        ];
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'FieldSearch': {
              '__typename': 'query_root',
              'fieldSearch': {
                '__typename': 'v2_FieldSearchResult',
                'people': <Map<String, dynamic>>[],
                'requests': isPost ? <Map<String, dynamic>>[] : hits,
                'posts': isPost ? hits : <Map<String, dynamic>>[],
                'availability': 'ready',
              },
            },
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
                locale: locale,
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
            await tester.tap(
              find.byKey(const Key('constellation.app_bar.search')),
            );
            await tester.pumpAndSettle();
            await tester.enterText(find.byType(EditableText), query);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pumpAndSettle();

            expect(sent.single.operationName, 'FieldSearch');
            expect(sent.single.variables['query'], query);

            final unloadedRow = find.byKey(
              Key('constellation.field_search.$rowKind.outside-hit'),
            );
            final namedRow = find.byKey(
              Key('constellation.field_search.$rowKind.named-hit'),
            );
            final l10n = L10n.of(tester.element(unloadedRow))!;
            final unloadedMetadata = isPost
                ? l10n.constellationFieldSearchStatusHidden
                : dateFormatDay(
                    DateTime.parse(_activityAt),
                    locale: l10n.localeName,
                  );

            expect(
              find.descendant(
                of: unloadedRow,
                matching: find.text(unloadedTitle),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: unloadedRow,
                matching: find.textContaining(
                  unloadedMetadata,
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(of: namedRow, matching: find.text(namedTitle)),
              findsOneWidget,
            );
            for (final text in [
              'Ann',
              l10n.constellationFieldSearchStatusClosed,
            ]) {
              expect(
                find.descendant(
                  of: namedRow,
                  matching: find.textContaining(text, findRichText: true),
                ),
                findsOneWidget,
              );
            }
            expect(tester.takeException(), isNull);
            expect(
              find.textContaining(_unloadedAuthorId, findRichText: true),
              findsNothing,
              reason:
                  'The result must not display an account identifier as a name.',
            );
          },
        );
      },
    );
  }
}
