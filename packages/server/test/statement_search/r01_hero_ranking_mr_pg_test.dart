@Tags(['pg', 'mr'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:postgres/postgres.dart' show Sql;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';

import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/statement_consent_fixture.dart';

// Keep marker content and ordering, not the clock of the read or edit.
Object? _stable(Object? value) => switch (value) {
  final Json object => {
    for (final entry in object.entries)
      if (!const {
        'loadedAt',
        'updatedAt',
        'lastActivityAt',
      }.contains(entry.key))
        entry.key: _stable(entry.value),
  },
  final List<Object?> items => items.map(_stable).toList(),
  _ => value,
};

void main() {
  test(
    'Request and Post styling cannot change map order, search matches or Forward order',
    () async {
      final encoder = SwitchableEncoder();
      final f = await StatementConsentFixture.provision(
        scores: true,
        register: encoder.register,
      );
      final search = FieldSearchApi(f);
      final forward = ForwardSuggestionsApi(search);
      await search.reset();
      final scores = ScoreVisibility(f);
      addTearDown(scores.clear);
      await scores.clear();
      await scores.show(seekerId, subjectId);
      await scores.show(seekerId, otherAuthorId);
      await search.selfDescription(subjectId, wholePhrase);
      await search.selfDescription(otherAuthorId, bothTerms);
      final request = await forward.request();
      final post = await search.content.post(wholePhrase);
      await search.content.request(bothTerms);
      await search.content.post(bothTerms);

      final selection = selectEveryField(
        queriesAll
            .singleWhere((field) => field.name == 'constellationField')
            .type,
      );
      Future<Json> snapshot({String? icon, String? color}) async {
        final reply =
            jsonDecode(
                  await f.execute(
                    seekerId,
                    '{ constellationField $selection }',
                  ),
                )
                as Json;
        expect(reply['errors'], isNull, reason: '$reply');
        final map = (reply['data']! as Json)['constellationField']! as Json;
        // Field displays the edited Request's style. Check it independently
        // and compare every other marker field and the ordering unchanged.
        final marker = hits(map, requestsGroup).singleWhere(
          (row) => row['id'] == request,
        );
        expect(marker.remove('heroIconId'), icon);
        expect(marker.remove('heroColorId'), color);
        final groups = hitsOnly(await search.search(rankedQuery));
        final suggestions = await forward.suggest(request);
        for (final (group, id) in [
          (requestsGroup, request),
          (postsGroup, post),
        ]) {
          expect(hitIds(map, group), contains(id));
          expect(
            hitIds(groups, group),
            allOf(contains(id), hasLength(greaterThan(1))),
          );
        }
        expect(
          hitIds(suggestions, peopleGroup),
          containsAll([subjectId, otherAuthorId]),
        );
        for (final term in ['gear', 'blue']) {
          final result = await search.search(term);
          expect(hitIds(result, requestsGroup), isNot(contains(request)));
          expect(hitIds(result, postsGroup), isNot(contains(post)));
        }
        return {'map': _stable(map), 'groups': groups, 'forward': suggestions};
      }

      final baseline = await snapshot();
      for (final (icon, color) in [('gear', 'blue'), ('heart', 'green')]) {
        for (final id in [request, post]) {
          final rows = await f.pg.execute(
            Sql.named('''
UPDATE public.beacon SET hero_icon_id=@icon, hero_color_id=@color
WHERE id=@id RETURNING hero_icon_id, hero_color_id
'''),
            parameters: {'icon': icon, 'color': color, 'id': id},
          );
          expect(rows.single, [icon, color]);
          expect(
            await snapshot(icon: icon, color: color),
            baseline,
            reason: '$id: $icon/$color',
          );
        }
      }
    },
  );
}
