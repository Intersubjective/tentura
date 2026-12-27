// Field search from the server's answer through the production client to what
// the search view draws and speaks.
//
// `StatementApp` runs the production DI graph; only the HTTP transport, the
// realtime source and the platform plugins are faked. The one domain name
// used before it exists is `availability` on the search result: a typed value
// that differs per state (read dynamically, so that the suite compiles).

// The contract above is only checked at run time.
// ignore_for_file: avoid_dynamic_calls

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_search_case.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../support/a11y_spoken.dart';
import '../support/fake_app_navigator.dart';
import '../support/field_search_wire.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _boris = Profile(id: 'Uboris0000001', displayName: 'Boris Lind');
const _dina = Profile(id: 'Udina00000001', displayName: 'Dina Park');

const _query = 'PostgreSQL';
const _marias = 'Alex helped me set up PostgreSQL.';
const _alexs = 'I run PostgreSQL backups every week.';
const _noticeEn = 'Searching by keyword only';
const _weakHint = 'Try a different phrase or search by name.';
const _rowPrefix = 'constellation.field_search.';

final _openButton = find.byKey(const Key('constellation.app_bar.search'));
final _input = find.byType(EditableText);
final _prompt = find.byKey(const Key('${_rowPrefix}prompt'));
final _empty = find.byKey(const Key('${_rowPrefix}empty'));
final _failed = find.byKey(const Key('${_rowPrefix}error'));

Finder _person(Profile who) => find.byKey(Key('${_rowPrefix}person.${who.id}'));
Finder _request(String id) => find.byKey(Key('${_rowPrefix}request.$id'));
Finder _post(String id) => find.byKey(Key('${_rowPrefix}post.$id'));

/// The control that loads the next page.
Finder _more([Locale locale = _en]) =>
    onTopRoute(findMessage(RegExp(r'^Show more$'), locale));

/// The same control after its page failed, when it may offer another try.
Finder _moreOrRetry() =>
    onTopRoute(findMessage(RegExp(r'^(Show more|Try again|Retry)$'), _en));

Map<String, Object?> _byMaria([String text = _marias]) => searchPerson(
  alex,
  quote: searchQuote(maria, text, [
    if (text == _marias) (22, 32),
  ]),
);

final Map<String, Object?> _bySelf = searchPerson(
  alex,
  quote: searchQuote(alex, _alexs, [(6, 16)]),
);

/// Declares a test on the production Field screen of [accountA].
void _searchTest(
  String description,
  Future<void> Function(_Search search) body, {
  Locale locale = _en,
  Size surface = tallPhone,
}) => statementTest(description, (tester, app) async {
  // Layout slices wait for an idle frame, which a paused fake clock never has.
  final strategy = tester.binding.schedulingStrategy;
  tester.binding.schedulingStrategy =
      ({required priority, required scheduler}) => true;
  addTearDown(() => tester.binding.schedulingStrategy = strategy);
  tester.view.physicalSize = surface;
  final search = _Search(tester, app);
  try {
    await search.mount(locale);
    await body(search);
  } finally {
    // A request without an answer would keep the app from shutting down.
    search.server.releaseAll();
  }
});

class _Search {
  _Search(this.tester, this.app) : server = FieldSearchServer(app.peer) {
    server.contacts = {
      for (final person in [alex, _boris]) person.id: person.displayName,
    };
    app.peer.people.addAll({_boris.id: _boris, _dina.id: _dina});
  }

  final WidgetTester tester;
  final StatementApp app;
  final FieldSearchServer server;
  final navigator = FakeAppNavigator();

  Future<void> mount(Locale locale) async {
    GetIt.I.pushNewScope(
      init: (scope) => scope.registerSingleton<AppNavigator>(navigator),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => MultiBlocProvider(
          providers: [
            BlocProvider<AuthCubit>.value(value: GetIt.I<AuthCubit>()),
            BlocProvider<SettingsCubit>.value(value: GetIt.I<SettingsCubit>()),
            BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
            BlocProvider(create: (_) => HomeTabReselectCubit()),
          ],
          child: TenturaResponsiveScope(child: child!),
        ),
        home: Builder(builder: const ConstellationScreen().wrappedRoute),
      ),
    );
    await app.until(
      'the Field is on screen',
      () => server.fieldReads > 0 && _openButton.evaluate().isNotEmpty,
    );
    await app.settle();
  }

  Future<void> open() async {
    if (_input.evaluate().isEmpty) {
      await tester.tap(_openButton);
      await app.until('search opens', () => _input.evaluate().isNotEmpty);
    }
    await app.settle();
  }

  Future<void> close() async {
    await tester.tap(onTopRoute(find.byTooltip('Back')));
    await app.until('search closes', () => _input.evaluate().isEmpty);
  }

  /// Types [query] and waits for the request and for an answer not held back.
  Future<void> type(String query) async {
    await open();
    final before = server.callsWith(query).length;
    await tester.enterText(_input, query);
    await app.until(
      'the server is asked for "$query"',
      () => server.callsWith(query).length > before,
    );
    await app.settle();
  }

  Future<void> loadMore([Finder? control]) async {
    final target = control ?? _more();
    expect(target, findsOneWidget);
    await tester.tap(target);
    await app.settle();
  }

  /// The server tells this account that its relationships changed, and the
  /// Field is read again.
  Future<void> relationshipChanged() async {
    final before = server.fieldReads;
    app.realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.constellationField,
        aggregateId: accountA.id,
        actorUserId: accountA.id,
        operation: RealtimeOperation.update,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    // Two reads of the Field are two seconds apart by the clock on the wall.
    for (var i = 0; i < 600 && server.fieldReads == before; i++) {
      await app.settle(rounds: 1);
    }
    expect(server.fieldReads, greaterThan(before));
    await app.settle();
  }

  /// Group headers and row IDs of the search view, from top to bottom.
  List<String> get outline {
    const headers = {'People', 'Closest statements', 'Requests', 'Posts'};
    final row = RegExp(
      '^${RegExp.escape(_rowPrefix)}(?:person|request|post)\\.(.+)\$',
    );
    String? entryOf(Widget widget) => switch (widget) {
      Widget(key: ValueKey<String>(:final value)) =>
        row.firstMatch(value)?.group(1),
      RichText(:final text) when headers.contains(text.toPlainText()) =>
        text.toPlainText(),
      _ => null,
    };

    // Asking an element for its route makes it depend on that route, so only
    // the entries are asked.
    final entries = find.byWidgetPredicate((widget) => entryOf(widget) != null);
    final found = [
      for (final element in onTopRoute(entries).evaluate())
        (
          (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
          entryOf(element.widget)!,
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, entry) in found) entry];
  }

  /// What a person reads or hears in the search view.
  String get read => [...textsOnTopRoute(), ...spokenNodes()].join('\n');

  List<String> textsIn(Finder row) => [
    for (final element
        in find.descendant(of: row, matching: find.byType(RichText)).evaluate())
      if ((element.widget as RichText).text.toPlainText(
            includePlaceholders: false,
          )
          case final text when RegExp(r'\p{L}', unicode: true).hasMatch(text))
        text,
  ];

  String textOf(Finder row) => textsIn(row).join('\n');

  /// The parts of [quote] in [row] that are drawn unlike its first letter.
  List<String> emphasized(Finder row, String quote) {
    final paragraph = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().contains(quote),
        description: 'the original words "$quote"',
      ),
    );
    expect(paragraph, findsOneWidget);
    final styles = <TextStyle>[];
    void collect(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is TextSpan) {
        styles.addAll(List.filled(span.text?.length ?? 0, style));
        for (final child in span.children ?? const <InlineSpan>[]) {
          collect(child, style);
        }
      } else {
        styles.add(style);
      }
    }

    final text = tester.widget<RichText>(paragraph).text;
    collect(text, const TextStyle());
    final start = text.toPlainText().indexOf(quote);
    final parts = <String>[];
    var from = -1;
    for (var i = 0; i <= quote.length; i++) {
      final marked = i < quote.length && styles[start + i] != styles[start];
      if (marked && from < 0) from = i;
      if (!marked && from >= 0) {
        parts.add(quote.substring(from, i));
        from = -1;
      }
    }
    return parts;
  }
}

void main() {
  group('A statement match', () {
    for (final (language, query, quote, ranges, emphasized) in const [
      ('an English', 'PostgreSQL', _marias, [(22, 32)], ['PostgreSQL']),
      (
        'a Dutch',
        'hulp met PostgreSQL',
        'Alex hielp met PostgreSQL.',
        [(15, 25)],
        ['PostgreSQL'],
      ),
      (
        'a Russian',
        'настройка PostgreSQL',
        'Алекс помог с настройкой PostgreSQL.',
        [(14, 24), (25, 35)],
        ['настройкой', 'PostgreSQL'],
      ),
      (
        'an emoji-prefixed',
        'PostgreSQL',
        '🚲 $_marias',
        [(25, 35)],
        ['PostgreSQL'],
      ),
    ]) {
      _searchTest(
        'shows the person once with $language quote, its author by name and only the matched words emphasized',
        (search) async {
          expect(search.server.contacts, isNot(contains(maria.id)));
          search.server.answer(
            query,
            () => searchAnswer(
              people: [
                searchPerson(alex, quote: searchQuote(maria, quote, ranges)),
              ],
            ),
          );
          await search.type(query);

          expect(search.outline, ['People', alex.id]);
          expect(search.emphasized(_person(alex), quote), emphasized);
          final row = search.textOf(_person(alex));
          expect(row, contains(alex.displayName));
          expect(row, contains(maria.displayName));
          expect(search.read, isNot(contains(maria.id)));
          expect(search.read, isNot(contains(alex.id)));
        },
      );
    }

    for (final (locale, label) in const [
      (_en, 'Self-description'),
      (_ru, 'О себе'),
    ]) {
      _searchTest(
        'about oneself is attributed as "$label" in ${locale.languageCode}',
        (search) async {
          search.server.answer(
            _query,
            () => searchAnswer(people: [_bySelf]),
          );
          await search.type(_query);

          final row = search.textOf(_person(alex));
          expect(row, contains(_alexs));
          expect(row, contains('${alex.displayName} · $label'));
        },
        locale: locale,
      );
    }
  });

  group('Results by name and title', () {
    _searchTest(
      'show a person without a quote next to one who has one, and Requests and Posts as before',
      (search) async {
        search.server.answer(
          'alex',
          () => searchAnswer(
            people: [
              searchPerson(alex, reason: 'direct'),
              searchPerson(
                _boris,
                quote: searchQuote(maria, 'Boris drove Alex home.', [(12, 16)]),
              ),
            ],
            requests: [searchRequest('B-direct', 'Visit Alex')],
            posts: [searchPost('P-direct', 'Alex is back')],
          ),
        );
        await search.type('alex');

        expect(search.outline, [
          'People',
          alex.id,
          _boris.id,
          'Requests',
          'B-direct',
          'Posts',
          'P-direct',
        ]);
        expect(
          search.textsIn(_person(alex)).where((text) => text.length > 2),
          [alex.displayName],
          reason: 'A name match has no quote and no attribution',
        );
        expect(
          search.textOf(_person(_boris)),
          allOf(
            contains('Boris drove Alex home.'),
            contains(maria.displayName),
          ),
        );
        for (final (row, title) in [
          (_request('B-direct'), 'Visit Alex'),
          (_post('P-direct'), 'Alex is back'),
        ]) {
          final text = search.textOf(row);
          expect(text, contains(title));
          expect(text, contains(alex.displayName));
          expect(text, isNot(contains('Related')));
        }
      },
    );
  });

  group('Results in content only', () {
    for (final (locale, requests, posts) in const [
      (_en, 'Requests', 'Posts'),
      (_ru, 'Запросы', 'Посты'),
    ]) {
      _searchTest(
        'fill the Requests and Posts groups and label only matches by meaning as related in ${locale.languageCode}',
        (search) async {
          search.server.answer(
            _query,
            () => searchAnswer(
              requests: [
                searchRequest('B-word', 'PostgreSQL', reason: 'keyword'),
                searchRequest('B-meaning', 'DB 1', reason: 'semantic'),
              ],
              posts: [
                searchPost('P-meaning', 'DB 2', reason: 'semantic'),
                searchPost('P-whole', 'PostgreSQL', reason: 'wholeQuery'),
                searchPost('P-direct', 'PostgreSQL'),
              ],
            ),
          );
          await search.type(_query);

          expect(
            textsOnTopRoute(),
            allOf(contains(requests), contains(posts)),
          );
          expect(textsOnTopRoute(), isNot(contains('People')));
          expect(textsOnTopRoute(), isNot(contains('Люди')));
          expect(_empty, findsNothing);

          final related = StatementCopy(locale).translationsOf('Related');
          expect(related, isNotEmpty, reason: 'No label "Related"');
          bool labelled(Finder row) => related.any(search.textOf(row).contains);
          expect(labelled(_request('B-meaning')), isTrue);
          expect(labelled(_post('P-meaning')), isTrue);
          for (final row in [
            _request('B-word'),
            _post('P-whole'),
            _post('P-direct'),
          ]) {
            expect(row, findsOneWidget);
            expect(labelled(row), isFalse, reason: search.textOf(row));
          }
        },
        locale: locale,
      );
    }
  });

  _searchTest(
    'Each group follows the order of the server and shows an ID once, within an answer and across pages',
    (search) async {
      // One ID in two groups is two things.
      final shared = searchRequest(alex.id, 'Same ID as a person');
      search.server
        ..answer(
          _query,
          () => searchAnswer(
            people: [
              searchPerson(_dina, reason: 'direct'),
              _byMaria(),
              searchPerson(_dina, reason: 'direct'),
            ],
            requests: [
              searchRequest('B-z', 'Zebra'),
              shared,
              searchRequest('B-z', 'Zebra'),
            ],
            posts: [
              searchPost('P-z', 'Zoo'),
              searchPost('P-a', 'Ant'),
              searchPost('P-z', 'Zoo'),
            ],
            nextCursor: 'c2',
          ),
        )
        ..answer(
          _query,
          cursor: 'c2',
          () => searchAnswer(
            people: [
              _byMaria(),
              searchPerson(_boris, reason: 'direct'),
            ],
            requests: [searchRequest('B-a', 'Apple'), shared],
            posts: [searchPost('P-a', 'Ant'), searchPost('P-m', 'Moth')],
          ),
        );
      await search.type(_query);
      expect(search.outline, [
        'People',
        _dina.id,
        alex.id,
        'Requests',
        'B-z',
        alex.id,
        'Posts',
        'P-z',
        'P-a',
      ]);

      await search.loadMore();
      expect(search.outline, [
        'People',
        _dina.id,
        alex.id,
        _boris.id,
        'Requests',
        'B-z',
        alex.id,
        'B-a',
        'Posts',
        'P-z',
        'P-a',
        'P-m',
      ]);
    },
  );

  group('Without search by meaning', () {
    const states = ['disabled', 'unavailable', 'degraded', 'ready'];

    _searchTest(
      'the client tells the four states of the server apart',
      (search) async {
        Future<Object?> availability(String state) async {
          search.server.answer(
            'is $state',
            () => searchAnswer(availability: state, emptyReason: 'noMatches'),
          );
          final dynamic result = await search.app.valueOf(
            () => GetIt.I<ConstellationFieldSearchCase>().search(
              query: 'is $state',
              context: FieldSearchServer.context,
            ),
          );
          return result.availability as Object?;
        }

        final seen = [for (final state in states) await availability(state)];
        expect(seen, everyElement(isNotNull));
        expect(
          seen,
          everyElement(isNot(isA<String>())),
          reason: 'A typed value, not the text of the wire',
        );
        expect(seen.toSet(), hasLength(states.length));
        expect(
          [for (final state in states) await availability(state)],
          seen,
          reason: 'One state is always the same value',
        );
      },
    );

    _searchTest(
      'a notice says so above the hits or the empty state, and is absent when it works',
      (search) async {
        for (final state in states) {
          search.server
            ..answer(
              'hits $state',
              () => searchAnswer(
                people: [_byMaria()],
                requests: [searchRequest('B-1', 'Move it')],
                posts: [searchPost('P-1', 'Checklist')],
                availability: state,
              ),
            )
            ..answer(
              'none $state',
              () => searchAnswer(
                availability: state,
                emptyReason: 'noMatches',
              ),
            );
          final notice = state == 'ready'
              ? isNot(contains(_noticeEn))
              : contains(_noticeEn);

          await search.type('hits $state');
          expect(search.outline, [
            'People',
            alex.id,
            'Requests',
            'B-1',
            'Posts',
            'P-1',
          ]);
          expect(search.textOf(_person(alex)), contains(_marias));
          expect(search.read, notice, reason: '$state with hits');

          await search.type('none $state');
          expect(search.read, contains('No results for this search'));
          expect(search.read, notice, reason: '$state without hits');
        }
      },
    );
  });

  group('When every person matches by meaning only', () {
    // The quote repeats a word of the query that the server did not mark.
    const words = 'I restore scooters and repair radios.';
    final dina = searchPerson(
      _dina,
      reason: 'semantic',
      quote: searchQuote(_dina, words),
    );
    final alexToo = searchPerson(
      alex,
      reason: 'semantic',
      quote: searchQuote(maria, 'Alex mends bicycles.'),
    );
    final content = (
      requests: [searchRequest('B-1', 'Bike repair day')],
      posts: [searchPost('P-1', 'Bike repair workshop')],
    );

    _searchTest(
      'the group is headed Closest statements, quotes without emphasis and suggests another phrase',
      (search) async {
        search.server.answer(
          'bike repair',
          () => searchAnswer(
            people: [dina, alexToo],
            requests: content.requests,
            posts: content.posts,
          ),
        );
        await search.type('bike repair');

        expect(search.outline, [
          'Closest statements',
          _dina.id,
          alex.id,
          'Requests',
          'B-1',
          'Posts',
          'P-1',
        ]);
        expect(search.read, contains(_weakHint));
        expect(search.emphasized(_person(_dina), words), isEmpty);
        expect(
          search.textOf(_person(_dina)),
          contains('${_dina.displayName} · Self-description'),
        );
        expect(
          search.emphasized(_person(alex), 'Alex mends bicycles.'),
          isEmpty,
        );
        expect(search.textOf(_person(alex)), contains(maria.displayName));
      },
    );

    _searchTest(
      'one other match, also from a later page, makes the group People again',
      (search) async {
        final word = searchPerson(
          _boris,
          quote: searchQuote(maria, 'Boris can repair a bike.', [(10, 16)]),
        );
        search.server
          ..answer('mixed', () => searchAnswer(people: [dina, word]))
          ..answer(
            'later',
            () => searchAnswer(people: [dina], nextCursor: 'c2'),
          )
          ..answer(
            'later',
            cursor: 'c2',
            () => searchAnswer(people: [word]),
          );

        await search.type('mixed');
        expect(search.outline, ['People', _dina.id, _boris.id]);
        expect(search.read, isNot(contains(_weakHint)));
        expect(search.textOf(_person(_dina)), contains(words));

        await search.type('later');
        expect(search.outline, ['Closest statements', _dina.id]);
        await search.loadMore();
        expect(search.outline, ['People', _dina.id, _boris.id]);
        expect(search.read, isNot(contains(_weakHint)));
      },
    );
  });

  group('An empty result', () {
    final discloses = RegExp(
      r'hidden|block|private|скрыт|блокир|\d',
      caseSensitive: false,
    );

    Future<String> emptyCopy(_Search search, String reason) async {
      search.server.answer('zz', () => searchAnswer(emptyReason: reason));
      await search.type('zz');
      expect(search.outline, isEmpty);
      final copy = textsBeyond(textsOnTopRoute(), ['zz']).join('\n');
      expect(copy, isNot(matches(discloses)));
      return copy;
    }

    final invite = find.text('Invite someone');

    _searchTest(
      'in an empty network offers to invite someone and opens the invitations',
      (search) async {
        search.server.contacts = {};
        final copy = await emptyCopy(search, 'noVisiblePeople');
        expect(copy, contains('No people in your network yet'));
        expect(invite, findsOneWidget);

        await search.tester.tap(invite);
        await search.app.settle();
        expect(search.navigator.intents, [const NavIntent('openInvitations')]);
      },
    );

    // The Russian copy is free, but the app calls a statement «запись».
    for (final (locale, surface, none, example) in [
      (
        _en,
        tallPhone,
        r'\bno\b[^.]*\bstatements?\b|\bstatements?\b[^.]*\byet\b',
        r'[“"«„][^”"»]{8,}[”"»]|example|instance|e\.g\.|such as|\blike\b|could (say|write)',
      ),
      (
        _ru,
        smallPhone,
        '(нет|пока|ещё|еще)[^.]*(запис|текст|отзыв)|(запис|текст|отзыв)[^.]*(нет|пока|ещё|еще)',
        '[“"«„][^”"»]{8,}[”"»]|пример|скажем|вроде',
      ),
    ]) {
      _searchTest(
        'without any shared statement says so and gives an example of one in ${locale.languageCode}',
        (search) async {
          final copy = await emptyCopy(search, 'noVisibleStatements');
          expect(copy, matches(RegExp(none, caseSensitive: false)));
          expect(
            copy,
            matches(RegExp(example, caseSensitive: false)),
            reason: 'An example statement',
          );
          for (final other in [
            'No people in your network yet',
            'No results for this search',
            'Invite someone',
          ]) {
            expect(
              onTopRoute(findMessage(RegExp('^$other'), locale)),
              findsNothing,
            );
          }
        },
        locale: locale,
        surface: surface,
      );
    }

    _searchTest(
      'without matches advises another phrase or a name and offers no invitation',
      (search) async {
        final copy = await emptyCopy(search, 'noMatches');
        expect(copy, contains('No results for this search'));
        expect(copy.toLowerCase(), contains('different phrase'));
        expect(copy.toLowerCase(), contains('by name'));
        expect(invite, findsNothing);
      },
    );
  });

  group('Show more', () {
    _searchTest(
      'asks once for the exact next page, extends the groups and leaves after the last page',
      (search) async {
        search.server
          ..answer(
            _query,
            () => searchAnswer(
              people: [_byMaria()],
              posts: [searchPost('P-1', 'Checklist')],
              nextCursor: 'opaque/2==',
            ),
          )
          ..answer(
            _query,
            cursor: 'opaque/3==',
            () => searchAnswer(posts: [searchPost('P-2', 'Backups')]),
          );
        final second = search.server.hold(
          _query,
          cursor: 'opaque/2==',
          () => searchAnswer(
            people: [searchPerson(_dina, reason: 'direct')],
            requests: [searchRequest('B-1', 'Move it')],
            nextCursor: 'opaque/3==',
          ),
        );
        await search.type(_query);
        expect(find.text('Show more'), findsOneWidget);
        expect(
          search.tester.getTopLeft(_more()).dy,
          greaterThan(search.tester.getBottomLeft(_post('P-1')).dy - 1),
        );

        // Twice before the view can react, and again while it is loading.
        await search.tester.tap(_more());
        await search.tester.tap(_more(), warnIfMissed: false);
        await search.app.settle();
        if (_more().evaluate().isNotEmpty) {
          await search.tester.tap(_more(), warnIfMissed: false);
          await search.app.settle();
        }
        expect(search.outline, ['People', alex.id, 'Posts', 'P-1']);
        second.complete();
        await search.app.settle();

        expect(search.outline, [
          'People',
          alex.id,
          _dina.id,
          'Requests',
          'B-1',
          'Posts',
          'P-1',
        ]);
        await search.loadMore();
        expect(search.outline.last, 'P-2');
        expect(search.textOf(_person(alex)), contains(_marias));
        expect(_more(), findsNothing);
        expect(search.server.calls, [
          for (final cursor in [null, 'opaque/2==', 'opaque/3=='])
            (
              account: accountA.id,
              query: _query,
              context: FieldSearchServer.context,
              cursor: cursor,
            ),
        ]);
      },
    );

    _searchTest(
      'keeps the hits when a page fails and can ask for that page again',
      (search) async {
        search.server
          ..answer(
            _query,
            () => searchAnswer(people: [_byMaria()], nextCursor: 'c2'),
          )
          ..answer(
            _query,
            cursor: 'c2',
            () => throw SearchRefusal.ordinary,
          );
        await search.type(_query);
        await search.loadMore();
        expect(search.outline, ['People', alex.id]);
        expect(search.textOf(_person(alex)), contains(_marias));

        search.server.answer(
          _query,
          cursor: 'c2',
          () => searchAnswer(people: [searchPerson(_dina, reason: 'direct')]),
        );
        await search.loadMore(_moreOrRetry());
        expect(search.outline, ['People', alex.id, _dina.id]);
        expect(_moreOrRetry(), findsNothing);
        expect(search.server.callsWith(_query, cursor: 'c2'), hasLength(2));
        expect(search.server.callsWith(_query), hasLength(1));
      },
    );
  });

  group('An answer that comes too late is ignored', () {
    // What is still under way for the first query, and how it ends.
    final late =
        <(String, {bool firstPage, Map<String, Object?> Function() end})>[
          (
            'first page',
            firstPage: true,
            end: () => searchAnswer(
              people: [_byMaria()],
              availability: 'degraded',
              nextCursor: 'old-2',
            ),
          ),
          (
            'next page',
            firstPage: false,
            end: () => searchAnswer(
              people: [searchPerson(_dina, reason: 'direct')],
              availability: 'degraded',
              nextCursor: 'old-3',
            ),
          ),
          (
            'failed page',
            firstPage: false,
            end: () => throw SearchRefusal.ordinary,
          ),
          (
            'refused page',
            firstPage: false,
            end: () => throw SearchRefusal.stale,
          ),
        ];

    void nothingOfTheOldQuery(_Search search, String old) {
      for (final words in [
        _marias,
        maria.displayName,
        _dina.displayName,
        _noticeEn,
      ]) {
        expect(search.read, isNot(contains(words)), reason: old);
      }
      expect(_failed, findsNothing, reason: old);
      expect(_moreOrRetry(), findsNothing, reason: old);
      expect(
        search.server.calls.where((call) => call.query == old),
        hasLength(old.startsWith('first') ? 1 : 2),
        reason: 'Nothing more is asked for $old',
      );
    }

    /// Searches the first query and leaves [what] of it under way.
    Future<void Function()> begin(
      _Search search,
      (String, {bool firstPage, Map<String, Object?> Function() end}) what,
    ) async {
      final query = what.$1;
      if (what.firstPage) {
        final gate = search.server.hold(query, what.end);
        await search.type(query);
        return gate.complete;
      }
      search.server.answer(
        query,
        () => searchAnswer(people: [_byMaria()], nextCursor: 'old-2'),
      );
      final gate = search.server.hold(query, what.end, cursor: 'old-2');
      await search.type(query);
      expect(search.textOf(_person(alex)), contains(_marias));
      await search.loadMore();
      expect(search.server.callsWith(query, cursor: 'old-2'), hasLength(1));
      return gate.complete;
    }

    for (final newFirst in [true, false]) {
      _searchTest(
        'after another query was typed and answered ${newFirst ? 'before' : 'after'} it',
        (search) async {
          for (final (index, what) in late.indexed) {
            final finishOld = await begin(search, what);
            final query = 'new $index';
            final next = search.server.hold(
              query,
              () => searchAnswer(
                people: [
                  searchPerson(
                    _boris,
                    quote: searchQuote(_boris, 'I fix boats.'),
                  ),
                ],
              ),
            );
            await search.type(query);
            final finishNew = next.complete;
            (newFirst ? finishNew : finishOld)();
            await search.app.settle();
            nothingOfTheOldQuery(search, what.$1);
            (newFirst ? finishOld : finishNew)();
            await search.app.settle();
            nothingOfTheOldQuery(search, what.$1);
            expect(search.outline, ['People', _boris.id]);
            expect(search.textOf(_person(_boris)), contains('I fix boats.'));
          }
        },
      );
    }

    for (final (how, closes) in [
      ('the text was cleared', false),
      ('the search was closed', true),
    ]) {
      _searchTest('after $how', (search) async {
        for (final what in late) {
          final finishOld = await begin(search, what);
          if (closes) {
            await search.close();
          } else {
            await search.tester.enterText(_input, '');
            await search.app.settle();
          }
          finishOld();
          await search.app.settle();
          await search.open();
          expect(_prompt, findsOneWidget, reason: what.$1);
          expect(search.outline, isEmpty);
          nothingOfTheOldQuery(search, what.$1);
        }
      });
    }
  });

  group('When visibility changes under open results,', () {
    // Two pages are on screen, Alex first through the words of Maria.
    Future<void> showOldResults(_Search search) async {
      search.server
        ..answer(
          _query,
          () => searchAnswer(people: [_byMaria()], nextCursor: 'c2'),
        )
        ..answer(
          _query,
          cursor: 'c2',
          () => searchAnswer(
            people: [searchPerson(_dina, reason: 'direct')],
            nextCursor: 'c3',
          ),
        )
        ..answer(_query, cursor: 'c3', () => throw SearchRefusal.stale);
      await search.type(_query);
      await search.loadMore();
      expect(search.outline, ['People', alex.id, _dina.id]);
      expect(
        search.textOf(_person(alex)),
        allOf(contains(_marias), contains(maria.displayName)),
      );
    }

    void nothingOfMaria(_Search search) {
      expect(search.read, isNot(contains(_marias)));
      expect(search.read, isNot(contains(maria.displayName)));
      expect(
        textsAnywhere(search.tester).join('\n'),
        isNot(contains(_marias)),
      );
      expect(
        search.read,
        isNot(
          matches(
            RegExp(
              'remov|no longer|disappear|changed|withdrawn|updated',
              caseSensitive: false,
            ),
          ),
        ),
        reason: 'Nobody is told that something was removed',
      );
    }

    for (final (trigger, change) in <(String, Future<void> Function(_Search))>[
      (
        'a refused next page',
        (search) => search.loadMore(),
      ),
      (
        'a refreshed Field',
        (search) async {
          search.server.contacts = {...search.server.contacts}
            ..remove(maria.id);
          await search.relationshipChanged();
        },
      ),
    ]) {
      Future<void> begin(_Search search) async {
        if (trigger == 'a refreshed Field') {
          search.server.contacts = {
            ...search.server.contacts,
            maria.id: maria.displayName,
          };
          await search.relationshipChanged();
        }
        await showOldResults(search);
      }

      Future<void> rerun(_Search search) async {
        // Only the searches from the start, without a cursor, are counted.
        int fromStart() => search.server.callsWith(_query).length;
        final before = fromStart();
        await change(search);
        await search.app.until(
          'the query runs again from its start',
          () => fromStart() > before,
        );
        await search.app.settle();
        expect(search.server.calls.last.cursor, isNull);
        expect(
          search.server.calls.last.context,
          FieldSearchServer.context,
        );
      }

      _searchTest(
        '$trigger replaces the list, its order and the vanished words',
        (search) async {
          await begin(search);
          search.server.answer(
            _query,
            () => searchAnswer(
              people: [
                searchPerson(_boris, reason: 'direct'),
                _bySelf,
              ],
            ),
          );
          await rerun(search);
          expect(search.outline, ['People', _boris.id, alex.id]);
          expect(
            search.textOf(_person(alex)),
            allOf(
              contains(_alexs),
              contains('${alex.displayName} · Self-description'),
            ),
          );
          expect(_more(), findsNothing);
          nothingOfMaria(search);
        },
      );

      _searchTest('$trigger drops a person who is gone', (search) async {
        await begin(search);
        search.server.answer(
          _query,
          () => searchAnswer(people: [searchPerson(_boris, reason: 'direct')]),
        );
        await rerun(search);
        expect(search.outline, ['People', _boris.id]);
        nothingOfMaria(search);
      });

      _searchTest(
        '$trigger does not keep the old quotes when the new search fails',
        (search) async {
          await begin(search);
          search.server.answer(_query, () => throw SearchRefusal.ordinary);
          await rerun(search);
          expect(_person(alex), findsNothing);
          expect(_person(_dina), findsNothing);
          nothingOfMaria(search);
        },
      );
    }
  });

  group('Signing out with results open', () {
    for (final (pending, afterSignIn) in [
      ('first page', false),
      ('first page', true),
      ('next page', false),
      ('next page', true),
    ]) {
      _searchTest(
        'clears them, ignores a $pending that comes ${afterSignIn ? 'in the next session' : 'while signed out'}, and the next account starts empty',
        (search) async {
          const old = 'old words';
          void nothingLeft() {
            final everything = textsAnywhere(search.tester).join('\n');
            for (final words in [
              _query,
              old,
              _marias,
              maria.displayName,
              _dina.displayName,
              _noticeEn,
              'Show more',
            ]) {
              expect(everything, isNot(contains(words)));
            }
            expect(search.outline, isEmpty);
          }

          Map<String, Object?> last() => searchAnswer(
            people: [searchPerson(_dina, reason: 'direct')],
            availability: 'degraded',
            nextCursor: 'c3',
          );
          search.server.answer(
            _query,
            () => searchAnswer(
              people: [_byMaria()],
              availability: 'degraded',
              nextCursor: 'c2',
            ),
          );
          await search.type(_query);
          expect(search.textOf(_person(alex)), contains(_marias));
          expect(search.read, contains(_noticeEn));
          final gate = pending == 'next page'
              ? search.server.hold(_query, last, cursor: 'c2')
              : search.server.hold(old, last);
          if (pending == 'next page') {
            await search.loadMore();
          } else {
            await search.type(old);
          }
          final asked = search.server.calls.length;

          await search.app.signOut();
          nothingLeft();
          if (!afterSignIn) {
            gate.complete();
            await search.app.settle();
            nothingLeft();
          }

          await search.app.switchTo(accountB);
          await search.app.until(
            'the Field of the next account is on screen',
            () =>
                _openButton.evaluate().isNotEmpty ||
                _input.evaluate().isNotEmpty,
          );
          await search.open();
          expect(
            search.tester.widget<EditableText>(_input).controller.text,
            isEmpty,
          );
          expect(_prompt, findsOneWidget);
          if (afterSignIn) {
            gate.complete();
            await search.app.settle();
          }
          nothingLeft();
          expect(search.server.calls, hasLength(asked));

          search.server.answer(
            _query,
            () =>
                searchAnswer(people: [searchPerson(_boris, reason: 'direct')]),
          );
          await search.type(_query);
          expect(search.server.calls.skip(asked), [
            (
              account: accountB.id,
              query: _query,
              context: FieldSearchServer.context,
              cursor: null,
            ),
          ]);
          expect(search.outline, ['People', _boris.id]);
          expect(_more(), findsNothing);
        },
      );
    }
  });

  group('On a small phone', () {
    for (final locale in [_en, _ru]) {
      _searchTest(
        'every state fits, is in ${locale.languageCode} and scrolls to its last row',
        (search) async {
          final crowd = [
            for (var i = 0; i < 9; i++)
              Profile(id: 'Ucrowd${i}000000', displayName: 'Person Number$i'),
          ];
          search.app.peer.people.addAll({
            for (final person in crowd) person.id: person,
          });
          List<Map<String, Object?>> everybody(String reason) => [
            searchPerson(
              alex,
              reason: reason,
              quote: searchQuote(maria, _marias),
            ),
            searchPerson(
              _dina,
              reason: reason,
              quote: searchQuote(_dina, _alexs),
            ),
            for (final person in crowd)
              searchPerson(
                person,
                reason: reason,
                quote: searchQuote(maria, _marias),
              ),
          ];
          final requests = [
            searchRequest('B-1', 'Move the database', reason: 'semantic'),
          ];
          final posts = [searchPost('P-1', 'Checklist', reason: 'semantic')];
          final data = [
            _marias,
            _alexs,
            'Move the database',
            'Checklist',
            for (final person in [alex, maria, _boris, _dina, ...crowd])
              person.displayName,
            // A product name an example may use in any language.
            'PostgreSQL',
          ];
          Finder says(String english) =>
              onTopRoute(findMessage(RegExp(english), locale));
          const notice = '^Searching by keyword only';
          const closest = '^Closest statements';
          const weak = '^Try a different phrase or search by name';

          final states = <(String, Map<String, Object?>, List<String>, Finder)>[
            (
              'q1',
              searchAnswer(
                people: everybody('keyword'),
                requests: requests,
                posts: posts,
                nextCursor: 'c2',
              ),
              [],
              _more(locale),
            ),
            (
              'q2',
              searchAnswer(
                people: everybody('keyword'),
                posts: posts,
                availability: 'disabled',
              ),
              [notice],
              _post('P-1'),
            ),
            (
              'q3',
              searchAnswer(
                people: everybody('semantic'),
                requests: requests,
                posts: posts,
              ),
              [closest, weak],
              _post('P-1'),
            ),
            (
              'q4',
              searchAnswer(emptyReason: 'noVisiblePeople'),
              ['^No people in your network yet'],
              says('^Invite someone'),
            ),
            (
              'q5',
              searchAnswer(emptyReason: 'noVisibleStatements'),
              [],
              _empty,
            ),
            (
              'q6',
              searchAnswer(emptyReason: 'noMatches'),
              ['^No results for this search', '[Dd]ifferent phrase', 'by name'],
              _empty,
            ),
          ];
          final foreign = locale == _ru
              ? RegExp('[A-Za-z]{3,}')
              : RegExp('[А-Яа-яЁё]');
          final empties = <String>{};
          for (final (query, answer, messages, last) in states) {
            search.server.answer(query, () => answer);
            await search.type(query);
            expect(search.tester.takeException(), isNull, reason: query);

            final seen = <String>{};
            final expected = {...messages};
            void look() {
              seen.addAll(textsOnTopRoute());
              expected.removeWhere((text) => says(text).evaluate().isNotEmpty);
            }

            look();
            for (var i = 0; i < 40; i++) {
              if (last.hitTestable().evaluate().isNotEmpty &&
                  search.tester.getRect(last).bottom <= smallPhone.height) {
                break;
              }
              await search.tester.dragFrom(
                const Offset(180, 480),
                const Offset(0, -160),
              );
              await search.app.settle(rounds: 2);
              look();
            }
            expect(last.hitTestable(), findsOneWidget, reason: query);
            expect(
              search.tester.getRect(last).bottom,
              lessThanOrEqualTo(smallPhone.height),
              reason: '$query: the end of the list is reachable',
            );
            expect(search.tester.takeException(), isNull, reason: query);
            expect(expected, isEmpty, reason: '$query lacks these messages');
            for (final text in seen) {
              expect(copyOf(text, [...data, query]), isNot(matches(foreign)));
            }
            if (query.compareTo('q4') >= 0) empties.add(seen.join('|'));
          }
          expect(
            {for (final text in empties) text.replaceAll(RegExp(r'q\d'), '')},
            hasLength(3),
            reason: 'Each empty state says something of its own',
          );
        },
        locale: locale,
        surface: smallPhone,
      );
    }
  });
}
