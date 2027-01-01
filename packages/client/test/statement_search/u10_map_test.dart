// One search over the map and Overview, the previews it opens
// and the way back to its results, from the server's raw answers through the
// whole production app to what is drawn, spoken and focused.
//
// Row and node keys are those the Field has today. The return action is found
// by the name it is announced with.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../support/a11y_spoken.dart';
import '../support/field_journey.dart';
import '../support/field_search_view.dart';
import '../support/field_search_wire.dart';
import '../support/people_section_expectations.dart';
import '../support/profile_reach_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');
const _wide = Size(1280, 900);
const _medium = Size(660, 900);

const _boris = Profile(id: 'Uboris0000001', displayName: 'Boris Lind');
const _dina = Profile(id: 'Udina00000001', displayName: 'Dina Park');

const _query = 'PostgreSQL';
const _marias = 'Alex helped me set up PostgreSQL.';
const _backEn = 'Back to results';
const _backRu = 'Назад к результатам';

const _onField = 'B-move';
const _hiddenRequest = 'B-hidden';
const _hiddenPost = 'P-hidden';
const _post = 'P-list';
const _requestTitle = 'Move our database';
const _postText = 'Backup checklist';

final _backNames = {_en: _backEn, _ru: _backRu};
final _allPeople = {
  for (final person in [alex, _boris]) person.id: person.displayName,
};

final Map<String, Object?> _alexHit = searchPerson(
  alex,
  quote: searchQuote(maria, _marias, [(22, 32)]),
);

/// A person, a Request and a Post, each with one hit for [_query].
void _arrange(FieldSearchServer server) {
  server
    ..contacts = {..._allPeople}
    ..parts = {
      'requests': [fieldRequest(_onField, _requestTitle)],
      'posts': [fieldPost(_post, _postText)],
    }
    ..answer(
      _query,
      () => searchAnswer(
        people: [_alexHit],
        requests: [
          searchRequest(_onField, _requestTitle),
          searchRequest(_hiddenRequest, 'Old server room', hidden: true),
        ],
        posts: [
          searchPost(_post, _postText),
          searchPost(_hiddenPost, 'A retired post', hidden: true),
        ],
      ),
    );
}

/// Two pages that are longer than a phone is high.
void _arrangePages(FieldSearchServer server) {
  _arrange(server);
  List<Map<String, Object?>> requests(int from) => [
    for (var i = from; i < from + 9; i++) searchRequest('B-$i', 'Request $i'),
  ];
  server
    ..answer(
      _query,
      () => searchAnswer(
        people: [_alexHit],
        requests: requests(0),
        nextCursor: 'c2',
      ),
    )
    ..answer(
      _query,
      cursor: 'c2',
      () => searchAnswer(
        people: [searchPerson(_boris, reason: 'direct')],
        requests: requests(9),
        posts: [searchPost(_post, _postText)],
      ),
    );
}

Future<void> _loadSecondPage(FieldJourney field) async {
  final more = onTopRoute(findMessage(RegExp(r'^Show more$'), _en));
  await field.tester.scrollUntilVisible(
    more,
    200,
    scrollable: find
        .ancestor(of: anySearchRow.first, matching: find.byType(Scrollable))
        .first,
  );
  await field.tester.ensureVisible(more);
  await field.app.settle(rounds: 1);
  await field.tester.tap(more);
  await field.app.settle();
  expect(field.server.callsWith(_query, cursor: 'c2'), hasLength(1));
}

ScrollPosition _scrollOf(FieldJourney field, Finder row) =>
    Scrollable.of(field.tester.element(row)).position;

/// Every row of the results from the first to the last, however long the list.
Future<List<String>> _allRows(FieldJourney field) async {
  final found = <String>{};
  final position = _scrollOf(field, anySearchRow.first)..jumpTo(0);
  while (true) {
    await field.app.settle(rounds: 1);
    found.addAll(searchOutline());
    if (position.pixels >= position.maxScrollExtent) return found.toList();
    position.jumpTo(
      (position.pixels + 300).clamp(0, position.maxScrollExtent),
    );
  }
}

/// Scrolls [row] to the middle of the results, which build rows on demand.
Future<void> _scrollTo(FieldJourney field, Finder row) async {
  await field.bring(row);
  await Scrollable.ensureVisible(
    field.tester.element(row),
    alignment: 0.5,
  );
  await field.app.settle(rounds: 2);
}

String _textOf(Finder row) => textsWithin(row).join('\n');

void main() {
  fieldTest(
    'Without retired capabilities, People keeps directory order and both counts on the right person',
    path: kPathNetwork,
    window: const Size(375, 1600),
    arrange: (_) {},
    before: (app) {
      _servePeople(app);
      app.peer.surroundings['personFriendContextBatch'] = [
        {
          '__typename': 'v2_PersonFriendContext',
          'subjectId': alex.id,
          'activeForwardsToCount': 7,
          'coInvolvedBeaconsCount': 2,
        },
        {
          '__typename': 'v2_PersonFriendContext',
          'subjectId': maria.id,
          'activeForwardsToCount': 3,
          'coInvolvedBeaconsCount': 5,
        },
      ];
    },
    (field) async {
      await field.app.until(
        'four People rows',
        () => [_dina, _boris, maria, alex].every(
          (person) => accountRow(person.displayName).evaluate().isNotEmpty,
        ),
      );
      await field.app.settle();
      expectPeopleVerticalOrder(field.tester, [
        for (final person in [_dina, _boris, maria, alex])
          accountRow(person.displayName),
      ]);
      final l10n = lookupL10n(_en);
      for (final (person, active, shared) in [(alex, 7, 2), (maria, 3, 5)]) {
        final counts = [
          l10n.friendContextInboxShort(active),
          l10n.friendContextSharedShort(shared),
        ];
        expect(
          personRowCopy(accountRow(person.displayName)),
          containsAll(counts),
        );
        for (final other in [
          _dina,
          _boris,
          maria,
          alex,
        ].where((row) => row != person)) {
          for (final count in counts) {
            expect(
              personRowCopy(accountRow(other.displayName)),
              isNot(contains(count)),
            );
          }
        }
      }
      expect(
        GetIt.I
            .findAll<Object>(inAllScopes: true)
            .map((obj) => obj.runtimeType.toString()),
        isNot(contains('CapabilityRepository')),
        reason: 'Reading People must not instantiate the retired repository',
      );
    },
  );
  group('Searching from the map and from Overview', () {
    fieldTest(
      'shows the same groups, rows and quote, and opens a preview in the view it started from',
      arrange: _arrange,
      (field) async {
        final seen = <(List<String>, List<String>)>[];
        for (final map in [true, false]) {
          if (!map) await field.showOverview();
          for (final (kind, id) in const [
            (FieldItem.person, 'Ualex00000001'),
            (FieldItem.request, _onField),
            (FieldItem.post, _post),
          ]) {
            await field.search(_query);
            expect(searchOutline(), [
              'People',
              alex.id,
              'Requests',
              _onField,
              _hiddenRequest,
              'Posts',
              _post,
              _hiddenPost,
            ]);
            expect(
              _textOf(searchRow(FieldItem.person, alex.id)),
              allOf(contains(_marias), contains(maria.displayName)),
            );
            expect(
              emphasizedParts(
                field.tester,
                searchRow(FieldItem.person, alex.id),
                _marias,
              ),
              [_query],
            );
            seen.add((
              searchOutline(),
              [
                for (final row in anySearchRow.evaluate())
                  _textOf(find.byElementPredicate((e) => e == row)),
              ],
            ));

            await field.pick(kind, id);
            expect(field.isMap, map, reason: 'The view stays');
            await field.backToField();
            expect(field.isMap, map, reason: 'The view stays');
          }
        }
        for (final other in seen.skip(1)) {
          expect(other.$1, seen.first.$1);
          expect(other.$2, seen.first.$2);
        }
      },
    );
  });

  group('The filters of the Field', () {
    void arrange(FieldSearchServer server) {
      final now = DateTime.now().toUtc();
      final today = now.toIso8601String();
      server
        ..contacts = {
          for (final person in [alex, maria, _boris, _dina])
            person.id: person.displayName,
        }
        ..parts = {
          'requests': [
            fieldRequest(
              'B-plain',
              'Fix the roof',
              needs: ['tools', 'transport'],
              primaryNeed: 'tools',
              lastActivityAt: today,
            ),
            fieldRequest(
              'B-place',
              'Plant a tree',
              author: maria,
              address: 'Canal Street 5',
              lastActivityAt: today,
            ),
            fieldRequest(
              'B-soon',
              'Paint a fence',
              author: _boris,
              needs: ['pets'],
              endAt: now.add(const Duration(days: 2)).toIso8601String(),
              lastActivityAt: today,
            ),
            fieldRequest(
              'B-quiet',
              'Carry a piano',
              author: _dina,
              lastActivityAt: now
                  .subtract(const Duration(days: 60))
                  .toIso8601String(),
            ),
          ],
        };
    }

    for (final (locale, heading, included) in const [
      (_en, 'Capability', 'Include requests without a date'),
      (_ru, 'Навык', 'Включать запросы без даты'),
    ]) {
      fieldTest(
        'offer no capability although Requests have needs, and still work, in ${locale.languageCode}',
        arrange: arrange,
        window: _wide,
        locale: locale,
        (field) async {
          const all = ['B-plain', 'B-place', 'B-soon', 'B-quiet'];
          List<String> onMap() => [
            for (final id in all)
              if (mapNode(id).evaluate().isNotEmpty) id,
          ];
          bool badge() => field.tester
              .widget<Badge>(
                find.descendant(
                  of: find.byKey(const Key('constellation.app_bar.filters')),
                  matching: find.byType(Badge),
                ),
              )
              .isLabelVisible;
          expect(onMap(), all);
          expect(badge(), isFalse);

          await field.openFilters();
          expect(
            find.byWidgetPredicate(
              (widget) => switch (widget.key) {
                ValueKey<String>(:final value) => value.startsWith(
                  'constellation.filter.capability',
                ),
                _ => false,
              },
            ),
            findsNothing,
          );
          expect(find.text(heading), findsNothing);
          for (final need in [
            if (locale == _ru) 'Инструменты' else 'Tools',
            if (locale == _ru) 'Транспорт' else 'Transport',
            if (locale == _ru) 'Животные' else 'Pets',
          ]) {
            expect(find.text(need), findsNothing, reason: need);
          }
          final undated = field.filter('include_unspecified');
          expect(
            find.descendant(of: undated, matching: find.text(included)),
            findsOneWidget,
          );

          for (final (option, any, expected) in const [
            ('location.hasLocation', 'location.any', ['B-place']),
            (
              'location.unspecified',
              'location.any',
              ['B-plain', 'B-soon', 'B-quiet'],
            ),
            (
              'timing.undated',
              'timing.any',
              ['B-plain', 'B-place', 'B-quiet'],
            ),
            (
              'activity.within_30',
              'activity.any',
              ['B-plain', 'B-place', 'B-soon'],
            ),
          ]) {
            await field.choose(field.filter(option));
            expect(onMap(), expected, reason: option);
            // The badge has never counted the activity.
            if (!option.startsWith('activity')) {
              expect(badge(), isTrue, reason: option);
            }
            await field.choose(field.filter(any));
            expect(onMap(), all, reason: any);
            expect(badge(), isFalse, reason: any);
          }
          await field.choose(field.filter('timing.within_7'));
          expect(onMap(), all, reason: 'Undated Requests are included');
          await field.choose(undated);
          expect(onMap(), ['B-soon']);
          await field.choose(undated);

          for (final (id, variable) in [
            (TestIds.constellationFilterShowClosed, 'showClosed'),
            (
              TestIds.constellationFilterParticipatedOnly,
              'participatedOnly',
            ),
          ]) {
            await field.choose(find.byKey(TestIds.key(id)));
            expect(
              field.server.fieldVariables.last,
              containsPair(variable, true),
            );
          }
        },
      );
    }
  });

  group('What a Request needs', () {
    final soon = DateTime.now().toUtc().add(const Duration(days: 3));

    void arrange(FieldSearchServer server) {
      Map<String, Object?> request(
        String id, {
        String title = 'Fix the roof',
        bool needs = false,
      }) => fieldRequest(
        id,
        title,
        needs: needs ? ['tools', 'transport'] : const [],
        primaryNeed: needs ? 'tools' : null,
        status: 7,
        address: 'Canal Street 5',
        endAt: soon.toIso8601String(),
      );
      server
        ..contacts = {..._allPeople}
        ..parts = {
          'requests': [
            request('B-plain'),
            request('B-needy', needs: true),
            request('B-untitled', title: '', needs: true),
          ],
        };
    }

    Matcher silentOnNeeds() {
      return allOf(
        isNot(contains('Tools')),
        isNot(contains('Transport')),
      );
    }

    fieldTest(
      'is on neither its card, its preview nor the panel of its author, unlike its date, place and coverage',
      arrange: arrange,
      window: const Size(580, 3200),
      (field) async {
        field.app.peer.surroundings['personFieldItems'] = personFieldItems([
          {
            '__typename': 'v2_PersonFieldItem',
            'id': 'B-needy',
            'kind': 0,
            'authorId': alex.id,
            'title': 'Fix the roof',
            'rootExcerpt': '',
            'status': 7,
            'hidden': false,
            'canHide': true,
            'lastActivityAt': '2026-12-19T10:00:00.000Z',
            'expiresAt': null,
          },
        ]);

        final previews = <List<String>>[];
        for (final id in ['B-plain', 'B-needy', 'B-untitled']) {
          await field.tapNode(FieldItem.request, id);
          previews.add(textsWithin(previewOf(FieldItem.request)));
          await field.closePreview(FieldItem.request);
        }
        expect(
          previews.first.join('\n'),
          allOf(
            contains('Fix the roof'),
            contains('Canal Street 5'),
            matches(RegExp('due in [23]d')),
          ),
        );
        expect(previews[1], previews.first);
        expect(
          previews[2].join('\n'),
          allOf(contains('Unspecified need'), silentOnNeeds()),
        );

        await field.tapNode(FieldItem.person, alex.id);
        await field.app.until(
          'the panel lists what its person asks for',
          () => _textOf(
            previewOf(FieldItem.person),
          ).contains('Fix the roof'),
        );
        expect(
          _textOf(previewOf(FieldItem.person)),
          allOf(contains('Fix the roof'), silentOnNeeds()),
        );
      },
    );

    fieldTest(
      'changes neither its marker nor its label on the map',
      arrange: arrange,
      window: _wide,
      (field) async {
        final plain = drawnIn(mapNode('B-plain'));
        expect(plain, isNotEmpty);
        expect(drawnIn(mapNode('B-needy')), plain);
        Finder label(String id) =>
            find.byKey(Key('constellation.label.fr:$id'));
        expect(drawnIn(label('B-plain')).join(), contains('Fix the roof'));
        expect(drawnIn(label('B-needy')), drawnIn(label('B-plain')));
        expect(spokenNodes().join('\n'), silentOnNeeds());
      },
    );
  });

  group('The People directory', () {
    fieldTest(
      'keeps its sections, order, context, name search and tag menu, and shows no capabilities',
      path: kPathNetwork,
      window: const Size(375, 1600),
      arrange: (_) {},
      before: _servePeople,
      (field) async {
        final (:tester, :app) = (tester: field.tester, app: field.app);
        List<String> names() {
          final found = [
            for (final person in [alex, maria, _boris, _dina])
              if (find.text(person.displayName).hitTestable().evaluate()
                  case final texts when texts.isNotEmpty)
                (
                  tester.getTopLeft(find.text(person.displayName)).dy,
                  person.displayName,
                ),
          ]..sort((a, b) => a.$1.compareTo(b.$1));
          return [for (final (_, name) in found) name];
        }

        await app.until(
          'the directory is on screen',
          () => names().length == 4,
        );
        await app.settle();
        expect(names(), [
          'Dina Park',
          'Boris Lind',
          'Maria Novak',
          'Alex Stone',
        ]);
        expectPeopleVerticalOrder(tester, [
          expectPeopleSectionHeader(tester, 'New', 1),
          accountRow('Dina Park'),
          expectPeopleSectionHeader(tester, 'Trusted', 3),
          accountRow('Boris Lind'),
          accountRow('Maria Novak'),
          accountRow('Alex Stone'),
        ]);

        final l10n = lookupL10n(_en);
        List<String> row(Profile person) =>
            personRowCopy(accountRow(person.displayName));
        expect(row(maria), [
          'Maria Novak',
          startsWith(l10n.trustSentenceMutual),
        ]);
        expect(row(alex), [
          'Alex Stone',
          l10n.friendContextSharedShort(2),
          contains('3h'),
        ]);
        for (final gone in [
          'Tools',
          'Transport',
          'Helped with',
          'Offered help',
          'Often forwarded for',
        ]) {
          expect(onScreen, isNot(contains(gone)));
        }

        await tester.longPress(find.text('Maria Novak'));
        await app.settle();
        expect(find.text(l10n.peopleTagsAddToTag), findsOneWidget);
        await app.goBack();

        final input = find.byType(EditableText);
        if (input.evaluate().isEmpty) {
          await tester.tap(find.byIcon(Icons.search).first);
          await app.settle();
        }
        await tester.enterText(input.first, 'lind');
        await app.settle();
        expect(names(), ['Boris Lind']);
      },
    );
  });

  group('"Back to results"', () {
    const items = [
      (FieldItem.person, 'Ualex00000001'),
      (FieldItem.request, _onField),
      (FieldItem.post, _post),
    ];

    for (final (locale, window) in const [(_en, _wide), (_ru, smallPhone)]) {
      final name = _backNames[locale]!;
      fieldTest(
        'is a curved arrow in every preview opened from a result, and in no other, in ${locale.languageCode} at ${window.width.toInt()}',
        arrange: _arrange,
        window: window,
        locale: locale,
        (field) async {
          for (final (kind, id) in items) {
            await field.tapNode(kind, id);
            expect(onScreen, isNot(contains(name)), reason: '${kind.name} tap');
            final others = field.actionsIn(previewOf(kind));
            expect(others, isNotEmpty);
            await field.closePreview(kind);

            await field.search(_query);
            await field.pick(kind, id);
            final place = await field.button(name);
            expect(place.width, greaterThanOrEqualTo(48));
            expect(place.height, greaterThanOrEqualTo(48));
            final icons = [
              for (final element in find.byType(Icon).hitTestable().evaluate())
                if (place.overlaps(
                  MatrixUtils.transformRect(
                    (element.renderObject! as RenderBox).getTransformTo(null),
                    Offset.zero & element.size!,
                  ),
                ))
                  (element.widget as Icon).icon,
            ];
            expect(icons, hasLength(1), reason: 'The arrow');
            expect(
              const [
                Icons.arrow_back,
                Icons.arrow_back_ios,
                Icons.arrow_back_ios_new,
                Icons.chevron_left,
                Icons.close,
              ],
              isNot(contains(icons.single)),
              reason: 'A plain Back or Close, not the curved arrow',
            );
            expect(
              field.actionsIn(previewOf(kind))
                ..removeWhere((action) => action.contains(name)),
              others,
              reason: 'The other actions of the ${kind.name}',
            );
            await field.backToField();
          }
        },
      );
    }

    fieldTest(
      'has time to be used: a person opened from a result stays until they are left',
      arrange: _arrange,
      window: smallPhone,
      (field) async {
        await field.search(_query);
        await field.pick(FieldItem.person, alex.id);
        await field.tester.pump(const Duration(seconds: 3));
        await field.app.settle();
        expect(field.shows(FieldItem.person), isTrue);
        await field.closePreview(FieldItem.person);
      },
    );

    fieldTest(
      'restores the query, every loaded row, the scroll offset and the focused row without moving the map',
      arrange: _arrangePages,
      window: smallPhone,
      (field) async {
        await field.search(_query);
        await _loadSecondPage(field);
        final rows = await _allRows(field);
        expect(rows, containsAll(['B-0', 'B-17', _boris.id, _post]));

        final row = searchRow(FieldItem.request, 'B-12');
        await _scrollTo(field, row);
        final offset = _scrollOf(field, row).pixels;
        expect(offset, greaterThan(100));
        final top = field.tester.getTopLeft(row).dy;
        await field.pick(FieldItem.request, 'B-12');
        final camera = field.camera;
        final asked = field.server.calls.length;

        await field.press(_backEn);
        expect(field.showsPreview, isFalse);
        expect(field.query, _query);
        expect(row.hitTestable(), findsOneWidget);
        expect(_scrollOf(field, row).pixels, closeTo(offset, 1));
        expect(field.tester.getTopLeft(row).dy, closeTo(top, 1));
        expect(field.hasFocus(row), isTrue, reason: 'Focus on the picked row');
        expect(await _allRows(field), rows);
        expect(field.server.calls, hasLength(asked), reason: 'Nothing changed');
        field.expectCamera(camera);

        await field.backToField();
        field.expectCamera(camera);
        await field.openSearch();
        expect(field.query, isEmpty, reason: 'A new search starts empty');
        expect(anySearchRow, findsNothing);
      },
    );

    fieldTest(
      'asks again when relationships changed meanwhile, and no longer shows who is gone',
      arrange: _arrangePages,
      window: smallPhone,
      (field) async {
        await field.search(_query);
        await field.pick(FieldItem.request, 'B-0');
        final asked = field.server.callsWith(_query).length;
        field.server.answer(
          _query,
          () => searchAnswer(
            people: [searchPerson(_boris, reason: 'direct')],
            requests: [searchRequest('B-0', 'Request 0')],
          ),
        );
        await field.relationshipsBecome({_boris.id: _boris.displayName});

        await field.press(_backEn);
        await field.app.until(
          'the same query is asked again',
          () => field.server.callsWith(_query).length > asked,
        );
        await field.app.settle();
        expect(field.query, _query);
        expect(await _allRows(field), [
          'People',
          _boris.id,
          'Requests',
          'B-0',
        ]);
        expect(onScreen, isNot(contains(_marias)));
      },
    );

    fieldTest(
      'asks again when a published statement was withdrawn, and drops its row',
      arrange: _arrangePages,
      window: smallPhone,
      (field) async {
        await field.search(_query);
        final asked = field.server.callsWith(_query).length;
        field.server.answer(
          _query,
          () => searchAnswer(
            people: [searchPerson(_boris, reason: 'direct')],
          ),
        );
        field.app.realtime.emitChange(
          RealtimeEntityChange(
            kind: RealtimeEntityKind.profile,
            aggregateId: _boris.id,
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await field.app.until(
          'the same query is asked again',
          () => field.server.callsWith(_query).length > asked,
        );
        await field.app.settle();
        expect(await _allRows(field), ['People', _boris.id]);
      },
    );
  });

  group('With the keyboard and the system Back', () {
    for (final (size, window) in const [
      ('a phone', smallPhone),
      ('a medium window', _medium),
      ('a wide window', _wide),
    ]) {
      final besides = window == _wide;

      /// Back at the results: the preview is closed, the search is not.
      void expectResults(FieldJourney field, String after) {
        expect(field.showsPreview, isFalse, reason: after);
        expect(field.query, _query, reason: after);
        expect(
          searchRow(FieldItem.request, _onField).hitTestable(),
          findsOneWidget,
          reason: after,
        );
        expect(
          field.hasFocus(searchRow(FieldItem.request, _onField)),
          isTrue,
          reason: 'Focus $after',
        );
      }

      fieldTest(
        'Enter opens the focused result, Escape closes the preview and then the search, on $size',
        arrange: _arrange,
        window: window,
        (field) async {
          await field.search(_query);
          await field.tabTo(searchRow(FieldItem.request, _onField));
          await field.pressKey(LogicalKeyboardKey.enter);
          expect(field.shows(FieldItem.request), isTrue);
          expect(
            _textOf(previewOf(FieldItem.request)),
            contains(_requestTitle),
          );
          expect(field.buttons(_backEn), hasLength(1));
          expect(field.showsResults, besides);

          await field.pressKey(LogicalKeyboardKey.escape);
          expectResults(field, 'after Escape');
          await field.pressKey(LogicalKeyboardKey.escape);
          field.expectOnlyField();
        },
      );

      fieldTest(
        'Back does what the return action does and then closes the search, on $size',
        arrange: _arrange,
        window: window,
        (field) async {
          await field.search(_query);
          await field.pick(FieldItem.request, _onField);
          await field.app.goBack();
          expectResults(field, 'after Back');
          await field.app.goBack();
          field.expectOnlyField();

          await field.search(_query);
          await field.pick(FieldItem.request, _onField);
          await field.press(_backEn);
          expectResults(field, 'after the return action');
          await field.app.goBack();
          field.expectOnlyField();
        },
      );
    }
  });

  group('Locating a result', () {
    for (final window in const [smallPhone, _wide]) {
      fieldTest(
        'draws a hidden or filtered-out item for the time of the search and writes nothing, at ${window.width.toInt()}',
        window: window,
        arrange: (server) {
          _arrange(server);
          server.parts = {
            ...server.parts,
            'anchorProjection': _savedPlaceOf(alex.id),
          };
        },
        (field) async {
          // The filter leaves out the Request without an address.
          if (window == _wide) {
            await field.openFilters();
            await field.choose(field.filter('location.hasLocation'));
            await field.app.goBack();
            expect(mapNode(_onField), findsNothing);
          }
          final arrangement = field.arrangement;
          expect(arrangement, contains(startsWith('PERSON:${alex.id}')));
          final writes = [...field.fieldWrites];

          for (final (kind, id) in [
            (FieldItem.request, _hiddenRequest),
            (FieldItem.post, _hiddenPost),
            if (window == _wide) (FieldItem.request, _onField),
          ]) {
            await field.search(_query);
            await field.pick(kind, id);
            expect(field.cubit.state.selectedRequestId, id);
            expect(mapNode(id).hitTestable(), findsOneWidget, reason: id);
            expect(dashedOutline(id), findsOneWidget, reason: id);
            expect(field.arrangement, arrangement);

            await field.press(_backEn);
            expect(field.query, _query);
            expect(field.arrangement, arrangement);

            await field.backToField();
            expect(mapNode(id), findsNothing, reason: '$id leaves the map');
            expect(dashedOutline(id), findsNothing);
            expect(field.cubit.state.selectedRequestId, isNull);
          }
          expect(field.fieldWrites, writes, reason: 'Nothing is written');
          expect(field.arrangement, arrangement);

          await field.search(_query);
          await field.pick(FieldItem.request, _hiddenRequest);
          await field.press('Show again');
          expect(field.fieldWrites.skip(writes.length), ['fieldUnhide']);
        },
      );
    }

    fieldTest(
      'brings an item from beyond the map into view without an outline or a write',
      arrange: _arrange,
      window: smallPhone,
      (field) async {
        await field.lookAway();
        final away = field.camera;
        final writes = [...field.fieldWrites];
        await field.search(_query);
        await field.pick(FieldItem.request, _onField);
        expect(mapNode(_onField).hitTestable(), findsOneWidget);
        expect(dashedOutline(_onField), findsNothing);
        final found = field.camera;
        expect((found.topLeft - away.topLeft).distance, greaterThan(100));

        await field.press(_backEn);
        await field.backToField();
        field.expectCamera(found);
        expect(mapNode(_onField), findsOneWidget);
        expect(field.fieldWrites, writes);
      },
    );

    fieldTest(
      'keeps the personal tag that narrows the Field',
      arrange: _arrange,
      window: _wide,
      (field) async {
        await _chooseTag(field);
        await field.search(_query);
        await field.pick(FieldItem.request, _hiddenRequest);
        expect(field.tags.state.selectedOwn, {'Ta'});
        await field.press(_backEn);
        expect(field.tags.state.selectedOwn, {'Ta'});
        await field.backToField();
        expect(field.tags.state.selectedOwn, {'Ta'});
        expect(field.fieldWrites, isEmpty);
      },
      before: (app) => app.peer.surroundings.addAll(_personalTag),
    );
  });

  group('The window', () {
    final rail = find.byType(NavigationRail);

    for (final width in const [
      375.0,
      599.0,
      600.0,
      660.0,
      839.0,
      840.0,
      1280.0,
    ]) {
      fieldTest(
        '${width.toInt()} wide ${switch (width) {
          < 600 => 'shows the results or the preview',
          < 840 => 'shows the results or the preview beside the rail',
          840 => 'fits the results and the preview',
          _ => 'shows the results beside the map, also with a preview',
        }}',
        arrange: _arrange,
        window: Size(width, 900),
        (field) async {
          // Whom of the three the camera shows is up to the layout.
          final people = [
            for (final id in [accountA.id, alex.id, _boris.id]) mapNode(id),
          ];
          List<Offset> onMap() => [
            for (final person in people)
              if (person.hitTestable().evaluate().isNotEmpty)
                field.tester.getCenter(person),
          ];
          Rect results() => [
            for (final element in anySearchRow.hitTestable().evaluate())
              field.tester.getRect(
                find.byElementPredicate((e) => e == element),
              ),
          ].reduce((a, b) => a.expandToInclude(b));

          await field.search(_query);
          expect(field.tester.takeException(), isNull);
          expect(field.showsResults, isTrue);
          expect(field.showsPreview, isFalse);
          expect(
            rail,
            width < 600 ? findsNothing : findsOneWidget,
          );
          if (width >= 600) {
            final profile = field.tester
                .widget<NavigationRail>(rail)
                .destinations
                .last
                .label;
            expect(find.byWidget(profile).hitTestable(), findsOneWidget);
          }
          if (width < 840) {
            expect(onMap(), isEmpty, reason: 'One pane');
          }
          if (width == 1280) {
            expect(onMap(), isNotEmpty, reason: 'The map');
            expect(onMap().where(results().contains), isEmpty);
          }

          await field.pick(FieldItem.request, _onField);
          expect(field.tester.takeException(), isNull);
          expect(field.buttons(_backEn), hasLength(1));
          if (width < 840) expect(field.showsResults, isFalse);
          if (width == 1280) {
            expect(field.showsResults, isTrue);
            expect(mapNode(_onField).hitTestable(), findsOneWidget);
            expect(
              results().overlaps(
                field.tester.getRect(previewOf(FieldItem.request)),
              ),
              isFalse,
            );
          }

          await field.press(_backEn);
          expect(field.tester.takeException(), isNull);
          expect(field.showsResults, isTrue);
          expect(field.showsPreview, isFalse);
          await field.backToField();
          expect(field.tester.takeException(), isNull);
        },
      );
    }

    fieldTest(
      'can be resized over a preview without losing the search, the selection, the filters or the zoom',
      arrange: _arrangePages,
      window: _wide,
      before: (app) => app.peer.surroundings.addAll(_personalTag),
      (field) async {
        await _chooseTag(field);
        await field.openFilters();
        await field.choose(field.filter('activity.within_90'));
        await field.app.goBack();
        await field.search(_query);
        await _loadSecondPage(field);
        final rows = await _allRows(field);
        final row = searchRow(FieldItem.request, 'B-12');
        await _scrollTo(field, row);
        await field.pick(FieldItem.request, 'B-12');
        final arrangement = field.arrangement;
        final zoom = field.camera.zoom;
        final asked = field.server.calls.length;

        for (final width in const [839.0, 599.0, 1280.0]) {
          await field.resize(Size(width, 900));
          expect(field.tester.takeException(), isNull);
          expect(field.shows(FieldItem.request), isTrue, reason: '$width');
          expect(field.cubit.state.selectedRequestId, 'B-12');
          expect(field.arrangement, arrangement, reason: '$width');
          expect(field.camera.zoom, closeTo(zoom, 0.001), reason: '$width');
          expect(field.showsResults, width == 1280, reason: '$width');
        }
        expect(field.query, _query);

        await field.press(_backEn);
        expect(field.showsPreview, isFalse);
        expect(field.query, _query);
        expect(field.hasFocus(row), isTrue);
        for (final width in const [839.0, 599.0, 1280.0]) {
          await field.resize(Size(width, 900));
          expect(field.query, _query, reason: '$width');
          expect(field.hasFocus(row), isTrue, reason: 'Focus at $width');
        }
        expect(await _allRows(field), rows);
        expect(field.server.calls, hasLength(asked));
      },
    );

    fieldTest(
      'keeps the whole Field where it was when the search opens beside it and closes',
      arrange: _arrangePages,
      window: _wide,
      (field) async {
        await field.tester.tap(
          find.byKey(TestIds.key(TestIds.constellationFitAll)),
        );
        await field.app.settle();
        final camera = field.camera;
        final arrangement = field.arrangement;

        await field.search(_query);
        expect(field.showsResults, isTrue);
        field.expectCamera(camera);
        expect(field.arrangement, arrangement);

        await field.backToField();
        field.expectCamera(camera);
        expect(field.arrangement, arrangement);

        // A real change of the window still fits the whole Field again.
        await field.resize(const Size(700, 600));
        expect(field.camera.zoom, lessThan(camera.zoom - 0.05));
      },
    );

    fieldTest(
      'returns to the same results also while it is narrower than it was',
      arrange: _arrangePages,
      window: _wide,
      (field) async {
        await field.search(_query);
        await _loadSecondPage(field);
        final rows = await _allRows(field);
        final row = searchRow(FieldItem.request, 'B-12');
        await _scrollTo(field, row);
        await field.pick(FieldItem.request, 'B-12');
        await field.resize(const Size(599, 900));
        await field.press(_backEn);
        expect(field.query, _query);
        expect(row.hitTestable(), findsOneWidget);
        expect(field.hasFocus(row), isTrue);
        expect(await _allRows(field), rows);
      },
    );
  });

  fieldTest(
    'labels the viewer’s words about another person on the Field',
    arrange: (server) {
      _arrange(server);
      server.answer(
        _query,
        () => searchAnswer(
          people: [
            searchPerson(alex, quote: searchQuote(accountA, _marias)),
          ],
        ),
      );
    },
    window: smallPhone,
    locale: _ru,
    (field) async {
      await field.search(_query);
      final row = searchRow(FieldItem.person, alex.id);
      await field.bring(row);
      expect(_textOf(row), contains('Ваша запись'));
      expect(_textOf(row), isNot(contains(accountA.displayName)));
      expect(_textOf(row), contains(_marias));
    },
  );

  group('A result row', () {
    const dutch =
        'Alex hielp ons met het verhuizen van onze PostgreSQL-database naar '
        'een nieuwe server, controleerde daarna geduldig alle '
        'reservekopieën en legde de vrijwilligersorganisatie uit hoe het '
        'databasebeheerdershandboek werkt.';
    const own = 'Ik repareer fietsen en radio’s.';
    final at = dutch.indexOf(_query);

    void arrange(FieldSearchServer server) {
      _arrange(server);
      server.answer(
        _query,
        () => searchAnswer(
          people: [
            searchPerson(
              alex,
              quote: searchQuote(maria, dutch, [(at, at + _query.length)]),
            ),
            searchPerson(
              _dina,
              reason: 'semantic',
              quote: searchQuote(_dina, own),
            ),
          ],
          requests: [searchRequest(_onField, _requestTitle)],
          posts: [searchPost(_post, _postText)],
        ),
      );
    }

    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      for (final (locale, self) in const [
        (_en, 'Self-description'),
        (_ru, 'О себе'),
      ]) {
        fieldTest(
          'is one button that names the person, the quote and its author, with only matched words emphasized, in ${theme.name} ${locale.languageCode} on a phone',
          arrange: arrange,
          window: smallPhone,
          theme: theme,
          locale: locale,
          (field) async {
            await field.search(_query);
            final alexs = searchRow(FieldItem.person, alex.id);
            final dinas = searchRow(FieldItem.person, _dina.id);
            await field.bring(alexs);
            expect(
              Theme.of(field.tester.element(alexs)).brightness.name,
              theme.name,
            );
            for (final (row, quote, author, emphasized) in [
              (alexs, dutch, maria.displayName, [_query]),
              (dinas, own, self, const <String>[]),
            ]) {
              await field.tester.ensureVisible(row);
              await field.app.settle(rounds: 1);
              expect(emphasizedParts(field.tester, row, quote), emphasized);
              expect(_textOf(row), contains(author));
              final place = field.tester.getRect(row);
              final buttons = find.semantics
                  .byPredicate(
                    (node) =>
                        !node.isMergedIntoParent &&
                        node.getSemanticsData().flagsCollection.isButton &&
                        place.inflate(1).contains(semanticsRect(node).center),
                  )
                  .evaluate();
              expect(buttons, hasLength(1), reason: 'One button per row');
              final node = buttons.single;
              expect(semanticsRect(node).height, greaterThanOrEqualTo(48));
              expect(
                node.getSemanticsData().hasAction(SemanticsAction.tap),
                isTrue,
              );
              expect(
                spokenTextOf(node),
                allOf(
                  contains(row == alexs ? alex.displayName : _dina.displayName),
                  contains(quote),
                  contains(author),
                ),
              );
            }

            for (final (kind, id) in const [
              (FieldItem.person, 'Ualex00000001'),
              (FieldItem.request, _onField),
              (FieldItem.post, _post),
            ]) {
              await field.pick(kind, id);
              expect(field.tester.takeException(), isNull);
              final surface = previewOf(kind);
              final controls = find.descendant(
                of: surface,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is ButtonStyleButton || widget is IconButton,
                ),
              );
              final itemsSearch = find.descendant(
                of: surface,
                matching: find.byKey(
                  TestIds.key(TestIds.constellationPersonItemsSearch),
                ),
              );
              final clearItemsSearch = find.descendant(
                of: itemsSearch,
                matching: find.widgetWithIcon(IconButton, Icons.clear),
              );
              if (kind == FieldItem.person) {
                expect(clearItemsSearch, findsOneWidget);
                expect(
                  field.tester.widget<TextField>(itemsSearch).controller?.text,
                  isEmpty,
                );
                expect(
                  field.tester.widget<IconButton>(clearItemsSearch).onPressed,
                  isNull,
                );
              }
              // Clear stays mounted for IME stability but is not an available
              // action while the person-items search is empty. Include the
              // Material button built inside IconButton in that assertion.
              final emptySearchClear = find
                  .descendant(
                    of: clearItemsSearch,
                    matching: controls,
                    matchRoot: true,
                  )
                  .evaluate()
                  .toSet();
              for (final element in controls.evaluate().toList()) {
                final control = find.byElementPredicate((e) => e == element);
                await field.tester.ensureVisible(control);
                await field.app.settle(rounds: 1);
                expect(
                  control.hitTestable(),
                  emptySearchClear.contains(element)
                      ? findsNothing
                      : findsOneWidget,
                  reason:
                      '${kind.name} preview: ${element.widget.toStringShort()}',
                );
              }
              await field.press(_backNames[locale]!);
              expect(field.tester.takeException(), isNull);
              await field.bring(searchRow(FieldItem.post, _post));
            }
          },
        );
      }
    }
  });
}

/// One personal tag that Alex carries.
final _personalTag = <String, Object?>{
  'personTags': [
    {
      '__typename': 'v2_PersonTag',
      'id': 'Ta',
      'name': 'Neighbours',
      'glyph': '🏡',
      'color': 1,
      'ord': 1,
      'count': 1,
      'countOffField': 0,
    },
  ],
  'personTagMemberships': [
    {
      '__typename': 'v2_PersonTagMembership',
      'tagId': 'Ta',
      'personIds': [alex.id],
      'inherited': <Object>[],
    },
  ],
};

/// Four trusted people: Dina is new, the others talked to the viewer lately.
/// The server still sends the retired capability labels about them.
void _servePeople(StatementApp app) {
  final now = DateTime.now().toUtc();
  String ago(int hours) =>
      now.subtract(Duration(hours: hours)).toIso8601String();
  final people = [alex, maria, _boris, _dina];
  app.peer.people.addAll({for (final person in people) person.id: person});
  app.peer.surroundings.addAll({
    'vote_user': [
      for (final person in people)
        {
          '__typename': 'vote_user',
          'user': profileReachWire(
            person.copyWith(
              myVote: 1,
              score: 1,
              rScore: 1,
              isMutualFriend: true,
              subjectExplicitlyTrustsViewer: true,
            ),
          )['user_by_pk'],
        },
    ],
    'peopleListMeta': [
      for (final (index, person) in [_boris, maria, alex].indexed)
        {
          '__typename': 'v2_PeopleListMeta',
          'id': person.id,
          'newSince': null,
          'newReason': null,
          'lastInteractionAt': ago(index + 1),
        },
      {
        '__typename': 'v2_PeopleListMeta',
        'id': _dina.id,
        'newSince': ago(24),
        'newReason': 'invite',
        'lastInteractionAt': null,
      },
    ],
    'personFriendContextBatch': [
      {
        '__typename': 'v2_PersonFriendContext',
        'subjectId': alex.id,
        'activeForwardsToCount': 0,
        'coInvolvedBeaconsCount': 2,
      },
    ],
    'subjectiveTags': [
      for (final person in people)
        for (final (slug, tier) in [
          ('transport', 'ownOutcome'),
          ('tools', 'networkSeed'),
        ])
          {
            '__typename': 'v2_TagProjection',
            'subjectUserId': person.id,
            'tagSlug': slug,
            'tier': tier,
          },
    ],
    'personCapabilityCues': {
      '__typename': 'v2_v2_PersonCapabilityCuesPayload',
      'privateLabels': ['tools', 'transport'],
      'forwardReasonsByMe': <Object>[],
      'commitRoles': <Object>[],
      'closeAckByMe': <Object>[],
      'closeAckAboutMe': <Object>[],
      'viewerVisible': [
        {
          '__typename': 'v2_ViewerVisibleCapability',
          'slug': 'transport',
          'hasManualLabel': true,
        },
      ],
    },
  });
}

Future<void> _chooseTag(FieldJourney field) async {
  final chip = find.textContaining('Neighbours').hitTestable();
  await field.app.until('the tag is offered', () => chip.evaluate().isNotEmpty);
  await field.tester.tap(chip.first);
  await field.app.settle();
  expect(field.tags.state.selectedOwn, {'Ta'});
}

Map<String, Object?> _savedPlaceOf(String personId) => {
  '__typename': 'v2_ConstellationAnchorProjection',
  'revision': '1',
  'anchors': [
    {
      '__typename': 'v2_ConstellationAnchor',
      'targetKind': 'PERSON',
      'targetId': personId,
      'xUnits': 1.0,
      'yUnits': 1.0,
      'coordinateSpaceVersion': 1,
      'revision': '1',
      'placedAt': '2026-12-19T10:00:00.000Z',
    },
  ],
  'pinnedPeers': <Object?>[],
  'pinnedRequests': <Object?>[],
  'supportPeers': <Object?>[],
  'supportEdges': <Object?>[],
  'serverFilteredBeaconIds': <String>[],
  'serverFilteredBeaconCount': 0,
};
