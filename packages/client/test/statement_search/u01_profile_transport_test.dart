// Statements from the server's answer to the profile screen and to the
// signed-in account's own state, through the production client.

// The session state is reached through `StatementApp`'s run-time contract.
// ignore_for_file: avoid_dynamic_calls

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/friends/ui/widget/people_ordered_list.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../support/a11y_spoken.dart';
import '../support/fake_app_navigator.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _marias = 'Alex helped me set up PostgreSQL.';
const _alexs = 'I repair bicycles and old radios.';
const _requestId = 'Brequest00001';
const _requestTitle = 'Move the database';
const _en = Locale('en');
const _ru = Locale('ru');

final _named = profileRow('1', author: maria, text: _marias);
final _own = profileRow('2', author: alex, text: _alexs);
final _linked = profileRow(
  '1',
  author: maria,
  text: _marias,
  requestId: _requestId,
  requestTitle: _requestTitle,
);

/// Opens Alex's profile with [rows] as the server's statements and returns
/// the text on it.
Future<List<String>> _open(
  WidgetTester tester,
  StatementApp app,
  List<Map<String, Object?>> rows, {
  Locale locale = _en,
}) async {
  app.peer.answers['statementProfileList'] = (_) => rows;
  await app.openProfile(locale: locale);
  return textsOnScreen(tester);
}

double _top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

String _everythingRead(WidgetTester tester) =>
    [...textsOnScreen(tester), ...spokenNodes()].join('\n');

/// Everything the page draws besides the app bar, in tree order: texts, and
/// the chrome a section could leave behind without any text.
List<String> _drawnParts(WidgetTester tester) =>
    [
      for (final element
          in find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byWidgetPredicate((_) => true),
              )
              .evaluate())
        if (element.renderObject case RenderBox(:final size) when !size.isEmpty)
          ...switch (element.widget) {
            final RichText text => [copyOf(text.text.toPlainText())],
            Divider() || VerticalDivider() => ['<divider>'],
            ProgressIndicator() => ['<progress>'],
            TenturaTechCard() || Card() => ['<card>'],
            _ => const <String>[],
          },
    ]..removeWhere(
      // An icon's glyph, and a text that depends on today's date.
      (part) => part.isEmpty || part.startsWith('On Tentura since'),
    );

/// What Alex's profile draws when nobody has written a statement: the page
/// as it was before statements existed, and the action that writes one.
const _profileWithoutStatements = [
  'AS',
  'Alex Stone',
  'Send a request',
  '<card>',
  'You trust them',
  'You see each other',
  '<card>',
  'Only for you',
  'Your private tags',
  'Add tag',
  'Private note',
  'Add a note',
  '0/4000',
  'Save',
  'Write about Alex Stone',
  '<card>',
  'No mutual trust yet',
  'Network',
  '<card>',
  'Invite tree',
  '<divider>',
  'Requests from this person',
];

/// Collects the states of the cubits that are created while it is installed.
class _NewCubitStates extends BlocObserver {
  final _cubits = <BlocBase<dynamic>>{};
  final states = <String>[];

  @override
  void onCreate(BlocBase<dynamic> bloc) {
    super.onCreate(bloc);
    _cubits.add(bloc);
    states.add('${bloc.state}');
  }

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    if (_cubits.contains(bloc)) states.add('${change.nextState}');
  }
}

void main() {
  for (final locale in [_ru, _en]) {
    statementTest(
      'A decision notification updates my open profile cards ($locale)',
      (tester, app) async {
        final row = ownRow('1', text: 'Bike repair');
        app.peer.answers['statementOwnList'] = (_) => [row];
        final published = <Map<String, Object?>>[];
        await _open(tester, app, published, locale: locale);
        final edit = find.text(locale == _ru ? 'Изменить' : 'Edit');
        expect(edit, findsOneWidget);
        row['decision'] = 'approved';
        published.add(profileRow('1', author: accountA, text: 'Bike repair'));
        app.realtime.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.notification,
            aggregateId: 'Ndecision0001',
            operation: RealtimeOperation.insert,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await app.settle();
        expect(
          find.text(locale == _ru ? 'Одобрено' : 'Approved'),
          findsOneWidget,
        );
        expect(edit, findsNothing);
      },
    );
    for (final approved in [true, false]) {
      for (final people in [true, false]) {
        statementTest(
          'Live ${approved ? "approval and removal" : "decline"} on ${people ? "People" : "profile"} ($locale)',
          (tester, app) async {
            tester.view.physicalSize = const Size(375, 667);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final ru = locale == _ru;
            final row = ownRow('1', text: 'Bike repair');
            final published = <Map<String, Object?>>[];
            app.peer.answers['statementOwnList'] = (_) => [row];
            if (people) {
              await app.openPeople(
                PeopleOrderedList(
                  friends: {alex.id: alex},
                  friendContexts: const {},
                  listMeta: const {},
                ),
                locale: locale,
              );
            } else {
              await _open(tester, app, published, locale: locale);
            }
            Finder label(String text) => find.text(text, skipOffstage: false);
            final pending = people
                ? find.byIcon(Icons.pending_actions_outlined)
                : label(ru ? 'На рассмотрении' : 'Pending review');
            expect(pending, findsOneWidget);
            row['decision'] = approved ? 'approved' : 'declined';
            if (approved) {
              published.add(
                profileRow('1', author: accountA, text: 'Bike repair'),
              );
            }
            final hint = RealtimeEntityChange(
              kind: approved
                  ? RealtimeEntityKind.profile
                  : RealtimeEntityKind.notification,
              aggregateId: approved ? alex.id : 'Ndecision0001',
              operation: approved
                  ? RealtimeOperation.update
                  : RealtimeOperation.insert,
              source: RealtimeChangeSource.serverInvalidation,
            );
            app.realtime.emitChange(hint);
            await app.settle();
            expect(pending, findsNothing);
            final accepted = label(ru ? 'Одобрено' : 'Approved');
            if (!people) {
              expect(
                approved ? accepted : label(ru ? 'Отклонено' : 'Declined'),
                findsOneWidget,
              );
              expect(
                label(ru ? 'Изменить' : 'Edit'),
                approved ? findsNothing : findsOneWidget,
              );
            }
            if (approved) {
              published.clear(); // The private answer is still approved.
              app.realtime.emitChange(hint);
              await app.settle();
              expect(pending, findsNothing);
              expect(accepted, findsNothing);
              if (!people) {
                expect(
                  label(
                    ru ? 'Не опубликовано в профиле' : 'Not on profile',
                  ),
                  findsOneWidget,
                );
                expect(label('Bike repair'), findsOneWidget);
              }
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
    statementTest(
      'Failed private refresh keeps my cards until a successful empty read ($locale)',
      (tester, app) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        app.peer.answers['statementOwnList'] = (_) => [
          ownRow('1', text: 'Bike repair'),
        ];
        await _open(tester, app, [], locale: locale);
        final card = find.text('Bike repair', skipOffstage: false);
        expect(card, findsOneWidget);
        app.peer.answers['statementOwnList'] = (_) =>
            throw const PeerRejection(1002);
        app.realtime.emitCatchUp(accountId: accountA.id);
        await app.settle();
        expect(app.peer.callsTo('statementOwnList').length, greaterThan(1));
        expect(card, findsOneWidget);
        app.peer.answers['statementOwnList'] = (_) => [];
        app.realtime.emitCatchUp(accountId: accountA.id);
        await app.settle();
        expect(card, findsNothing);
      },
    );
    statementTest(
      'My cards on another profile: decisions and edits ($locale)',
      (tester, app) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        app.peer.answers['statementOwnList'] = (_) => [
          ownRow('1', text: 'Pending text'),
          ownRow('2', text: 'Declined text')..['decision'] = 'declined',
          ownRow('3', text: 'Approved text')..['decision'] = 'approved',
          ownRow('4', text: 'Other person', subject: maria),
        ];
        await _open(tester, app, [
          profileRow('3', author: accountA, text: 'Approved text'),
        ], locale: locale);
        final ru = locale == _ru;
        for (final label in [
          'Pending text',
          'Declined text',
          'Approved text',
          if (ru) 'На рассмотрении' else 'Pending review',
          if (ru) 'Одобрено' else 'Approved',
          if (ru) 'Отклонено' else 'Declined',
        ]) {
          expect(find.text(label, skipOffstage: false), findsOneWidget);
        }
        expect(
          find.text(ru ? 'Изменить' : 'Edit', skipOffstage: false),
          findsNWidgets(2),
        );
        expect(find.text('Other person', skipOffstage: false), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  group('Statements on another person’s profile', () {
    statementTest(
      'show the exact words in server order, each with who wrote them',
      (tester, app) async {
        final texts = await _open(tester, app, [_named, _own]);

        expect(app.peer.callsTo('statementProfileList'), isNotEmpty);
        for (final call in app.peer.callsTo('statementProfileList')) {
          expect(call.args, {'subjectId': alex.id});
        }
        expect(findWords(_marias), findsOneWidget);
        expect(findWords(_alexs), findsOneWidget);
        expect(findWords(maria.displayName), findsOneWidget);
        final selfLabel = findCopy(StatementCopy(_en).selfDescription, [
          alex.displayName,
          _marias,
          _alexs,
        ]);
        expect(selfLabel, findsOneWidget);

        // The author stands above or below the words, the same way for both.
        final byPosition = [
          ('Maria’s words', findWords(_marias)),
          ('Maria', findWords(maria.displayName)),
          ('Alex’s words', findWords(_alexs)),
          ('Self-description', selfLabel),
        ]..sort((a, b) => _top(tester, a.$2).compareTo(_top(tester, b.$2)));
        expect(
          byPosition.map((entry) => entry.$1),
          anyOf(
            orderedEquals([
              'Maria’s words',
              'Maria',
              'Alex’s words',
              'Self-description',
            ]),
            orderedEquals([
              'Maria',
              'Maria’s words',
              'Self-description',
              'Alex’s words',
            ]),
          ),
        );
        // The label names the person: in its own text or right beside it.
        final names = findWords(alex.displayName);
        expect(
          [
            for (var i = 0; i < names.evaluate().length; i++)
              (_top(tester, names.at(i)) - _top(tester, selfLabel)).abs(),
          ],
          contains(lessThan(48)),
          reason: 'A self-description is attributed by name: $texts',
        );
      },
    );

    statementTest(
      'leave no trace when there are none, and the rest of the profile stays',
      (tester, app) async {
        final empty = await _open(tester, app, []);
        expect(
          _drawnParts(tester),
          _profileWithoutStatements,
          reason: 'No heading, divider or other chrome without statements',
        );
        expect(app.peer.callsTo('statementProfileList'), isNotEmpty);
        final filled = await _open(tester, app, [_named]);
        expect(findWords(_marias), findsOneWidget);

        expect(
          textsBeyond(empty, filled),
          isEmpty,
          reason: 'Statements replace nothing on the profile',
        );
      },
    );

    statementTest('name the linked Request under the words', (
      tester,
      app,
    ) async {
      await _open(tester, app, [_linked, _own]);
      final title = findWords(_requestTitle);
      expect(title, findsOneWidget);
      expect(
        _top(tester, title),
        allOf(
          greaterThan(_top(tester, findWords(_marias))),
          lessThan(_top(tester, findWords(_alexs))),
        ),
      );
      expect(_everythingRead(tester), isNot(contains(_requestId)));

      final navigator = FakeAppNavigator();
      GetIt.I.pushNewScope(
        init: (scope) => scope.registerSingleton<AppNavigator>(navigator),
      );
      await tester.tap(title);
      await app.settle(rounds: 2);
      expect(
        navigator.named('openPath').single.args['path'],
        contains(_requestId),
        reason: 'The title opens the Request',
      );
    });

    statementTest(
      'do not reveal a Request link that the server left out in part or whole',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        final withLink = await _open(tester, app, [_linked]);
        final withoutLink = await _open(tester, app, [_named]);
        expect(findWords(_marias), findsOneWidget);
        expect(findWords(maria.displayName), findsOneWidget);
        expect(
          textsBeyond(withoutLink, withLink),
          isEmpty,
          reason: 'A hidden link is not hinted at',
        );
        final spokenWithoutLink = spokenNodes();

        for (final half in [
          {..._named, 'requestId': _requestId},
          {..._named, 'requestTitle': _requestTitle},
        ]) {
          final texts = await _open(tester, app, [half]);
          expect(texts, withoutLink, reason: 'Half a link is no link');
          expect(spokenNodes(), spokenWithoutLink);
          expect(_everythingRead(tester), isNot(contains(_requestId)));
          expect(_everythingRead(tester), isNot(contains(_requestTitle)));
        }
        semantics.dispose();
      },
    );

    statementTest(
      'offer a retry when they cannot be read, beside a working profile',
      (tester, app) async {
        final empty = await _open(tester, app, []);
        app.peer.answers['statementProfileList'] = connectionLost;
        await app.openProfile();

        final failed = textsOnScreen(tester);
        expect(
          textsBeyond(empty, failed),
          isEmpty,
          reason: 'The rest of the profile still renders',
        );
        final copy = StatementCopy(_en);
        final added = textsBeyond(failed, empty);
        final retry = findCopy(copy.retry);
        expect(retry, findsOneWidget);
        expect(
          added.where(
            (text) => !copy.retry.contains(copyOf(text)) && copy.knows(text),
          ),
          isNotEmpty,
          reason: 'The failure is explained: $added',
        );

        final before = app.peer.callsTo('statementProfileList').length;
        app.peer.answers['statementProfileList'] = (_) => [_named];
        await tester.ensureVisible(retry);
        await tester.pump();
        await tester.tap(retry);
        await app.until(
          'the statement replaces the failure',
          () => findWords(_marias).evaluate().isNotEmpty,
        );
        expect(
          app.peer.callsTo('statementProfileList').length,
          greaterThan(before),
        );
        expect(findWords(maria.displayName), findsOneWidget);
        expect(findCopy(copy.retry), findsNothing);
      },
    );

    for (final (cause, emit) in <(String, void Function(StatementApp))>[
      (
        'a relationship change',
        (app) => app.realtime.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.relationship,
            aggregateId: 'Urelation0001',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        ),
      ),
      (
        // The server marks a block with the blocker's id under this kind; see
        // RealtimeSyncCase.blockMarkers.
        'a block',
        (app) => app.realtime.emitChange(
          RealtimeEntityChange(
            kind: RealtimeEntityKind.constellationField,
            aggregateId: maria.id,
            operation: RealtimeOperation.insert,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        ),
      ),
      (
        'a realtime catch-up',
        (app) => app.realtime.emitCatchUp(accountId: accountA.id),
      ),
    ]) {
      statementTest('disappear while the profile is open after $cause', (
        tester,
        app,
      ) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, app, [_linked]);
        expect(
          _everythingRead(tester),
          allOf(
            contains(_marias),
            contains(maria.displayName),
            contains(_requestTitle),
          ),
        );
        final before = app.peer.callsTo('statementProfileList').length;

        app.peer.answers['statementProfileList'] = (_) => <Object?>[];
        emit(app);
        await app.until(
          'the statements are read again',
          () => app.peer.callsTo('statementProfileList').length > before,
        );
        await app.settle();

        expect(findWords(alex.displayName), findsWidgets);
        final everything = _everythingRead(tester);
        for (final gone in [_marias, maria.displayName, _requestTitle]) {
          expect(everything, isNot(contains(gone)));
        }
        semantics.dispose();
      });
    }

    for (final (locale, name, quote, title) in [
      (
        _en,
        'Maximiliana Konstantinopolskaya-Featherstonehaugh',
        'Alex spent three evenings with me on the database.\n'
            'We moved every table, checked the backups and wrote down how to '
            'do it again. I would ask for this help any time.',
        'Move the community library catalogue to a new server',
      ),
      (
        _ru,
        'Максимилиана Константинопольская-Рождественская',
        'Алекс три вечера помогал мне с базой данных.\n'
            'Мы перенесли все таблицы, проверили резервные копии и записали, '
            'как повторить это без посторонней помощи.',
        'Перенести каталог общественной библиотеки на новый сервер',
      ),
    ]) {
      statementTest(
        'fit a 375x667 phone in full, in ${locale.languageCode}',
        (tester, app) async {
          const ownWords = '«Radio» 1965–1980';
          final author = Profile(id: maria.id, displayName: name);
          app.peer.people[maria.id] = author;
          final empty = await _open(tester, app, [], locale: locale);
          expect(app.peer.callsTo('statementProfileList'), isNotEmpty);

          tester.view.physicalSize = smallPhone;
          await _open(
            tester,
            app,
            [
              profileRow(
                '1',
                author: author,
                text: quote,
                requestId: _requestId,
                requestTitle: title,
              ),
              profileRow('2', author: alex, text: ownWords),
            ],
            locale: locale,
          );
          expect(tester.takeException(), isNull);

          final copy = StatementCopy(locale);
          final data = [quote, ownWords, name, alex.displayName, title];
          final page = find.byType(Scrollable).first;
          for (final part in [
            findWords(quote),
            findWords(name),
            findWords(title),
            findWords(ownWords),
            findCopy(copy.selfDescription, data),
          ]) {
            tester.state<ScrollableState>(page).position.jumpTo(0);
            await tester.pump();
            await tester.scrollUntilVisible(part, 120, scrollable: page);
            expect(part, findsOneWidget);
            expect(tester.takeException(), isNull);
            final box = tester.getRect(part);
            expect(box.left, greaterThanOrEqualTo(0));
            expect(box.right, lessThanOrEqualTo(smallPhone.width));
          }
          for (final words in [quote, ownWords]) {
            tester.state<ScrollableState>(page).position.jumpTo(0);
            await tester.pump();
            await tester.scrollUntilVisible(
              findWords(words),
              120,
              scrollable: page,
            );
            final paragraph = tester.renderObject(findWords(words));
            if (paragraph is RenderParagraph) {
              expect(paragraph.didExceedMaxLines, isFalse);
            }
          }

          tester.view.physicalSize = tallPhone;
          await app.settle();
          for (final text in textsBeyond(textsOnScreen(tester), empty)) {
            expect(
              copy.knows(text, data),
              isTrue,
              reason: 'Not in the ${locale.languageCode} catalog: $text',
            );
          }
          if (locale == _ru) {
            expect(copy.selfDescription, everyElement(matches('[а-яА-Я]')));
          }
        },
      );

      statementTest(
        'explain a failed read on a 375x667 phone, in ${locale.languageCode}',
        (tester, app) async {
          final empty = await _open(tester, app, [], locale: locale);
          expect(app.peer.callsTo('statementProfileList'), isNotEmpty);
          tester.view.physicalSize = smallPhone;
          app.peer.answers['statementProfileList'] = connectionLost;
          await app.openProfile(locale: locale);

          final copy = StatementCopy(locale);
          final page = find.byType(Scrollable).first;
          final retry = findCopy(copy.retry);
          await tester.scrollUntilVisible(retry, 120, scrollable: page);
          expect(retry, findsOneWidget);
          expect(tester.takeException(), isNull);

          tester.view.physicalSize = tallPhone;
          await app.settle();
          final added = textsBeyond(textsOnScreen(tester), empty);
          expect(
            added.where(
              (text) => !copy.retry.contains(copyOf(text)) && copy.knows(text),
            ),
            isNotEmpty,
            reason: 'The failure is explained in the catalog’s words: $added',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  statementTest(
    'an author withdraws a statement about someone they can no longer find',
    (tester, app) async {
      final own = [ownRow('mine', text: 'Alex mended my bicycle.')];
      app.peer
        ..people.remove(alex.id)
        ..answers['statementProfileList'] = ((_) => <Object?>[])
        ..answers['statementOwnList'] = ((_) => [...own])
        ..answers['statementWithdraw'] = (call) {
          own.removeWhere(
            (row) => row['statementId'] == call.args.values.single,
          );
          return true;
        };
      final session = app.session;
      await app.valueOf(() async => await session.refreshOwnStatements());
      expect(wireFields(session.ownStatements, 'statementId'), ['S-mine']);

      await app.valueOf(
        () async => await session.withdraw(statementId: 'S-mine'),
      );
      await app.until(
        'the statement leaves the own list',
        () => (session.ownStatements as Iterable).isEmpty,
      );

      final fields = [for (final call in app.peer.calls) call.field];
      final withdrawal = fields.indexOf('statementWithdraw');
      expect(
        fields.take(withdrawal),
        everyElement('statementOwnList'),
        reason: 'Neither the profile nor the statement is looked up first',
      );
      expect(fields.skip(withdrawal + 1), contains('statementOwnList'));
      expect(app.peer.callsTo('statementWithdraw').single.args, {
        'statementId': 'S-mine',
      });
    },
  );

  statementTest(
    'a withdrawal is not undone by an older read that is still under way',
    (tester, app) async {
      final own = [ownRow('mine', text: 'Alex mended my bicycle.')];
      final gate = Completer<void>();
      app.peer
        ..answers['statementOwnList'] = ((_) => [...own])
        ..answers['statementWithdraw'] = (_) {
          own.clear();
          app.peer.answers['statementOwnList'] = (_) => <Object?>[];
          return true;
        };
      final session = app.session;
      await app.valueOf(() async => await session.refreshOwnStatements());
      final before = [...own];
      app.peer.answers['statementOwnList'] = (_) async {
        await gate.future;
        return before;
      };
      await app.begin(() async => await session.refreshOwnStatements());
      expect(app.peer.callsTo('statementOwnList'), hasLength(2));

      await app.begin(
        () async => await session.withdraw(statementId: 'S-mine'),
      );
      await app.until(
        'the own list is asked for anew',
        () => app.peer.callsTo('statementOwnList').length == 3,
      );
      gate.complete();
      await app.settle();
      expect(session.ownStatements, isEmpty);
    },
  );

  group('A decision on a revision that has changed since', () {
    const oldWords = 'Vera knows databases.';
    const newWords = 'Vera knows PostgreSQL well.';

    statementTest(
      'is refused, and the current wording is shown undecided',
      (tester, app) async {
        var current = reviewRow('old', text: oldWords);
        app.peer
          ..answers['statementReviewList'] = ((_) => [current])
          ..answers['statementDecide'] = (_) {
            current = reviewRow('new', text: newWords);
            throw const PeerRejection(1008);
          };
        final session = app.session;
        await app.valueOf(() async => await session.refreshReviews());
        expect(wireFields(session.reviews, 'text'), [oldWords]);

        await app.failureOf(
          () async => await session.decide(
            revisionId: 'R-old',
            decision: 'approved',
            note: null,
          ),
        );
        await app.settle();

        expect(wireFields(session.reviews, 'revisionId'), ['R-new']);
        expect(wireFields(session.reviews, 'text'), [newWords]);
        expect(wireFields(session.reviews, 'decision'), [null]);
        expect(app.peer.callsTo('statementReviewList'), hasLength(2));
        expect(
          app.peer.callsTo('statementDecide').single.args['revisionId'],
          'R-old',
          reason: 'Neither resent nor applied to the new wording',
        );
      },
    );

    statementTest(
      'drops the old wording even if the current one cannot be read',
      (tester, app) async {
        app.peer
          ..answers['statementReviewList'] = ((_) => [
            reviewRow('old', text: oldWords),
          ])
          ..answers['statementDecide'] = (_) => throw const PeerRejection(1008);
        final session = app.session;
        await app.valueOf(() async => await session.refreshReviews());
        expect(wireFields(session.reviews, 'text'), [oldWords]);

        app.peer.answers['statementReviewList'] = connectionLost;
        await app.failureOf(
          () async => await session.decide(
            revisionId: 'R-old',
            decision: 'approved',
            note: null,
          ),
        );
        await app.settle();
        expect(session.reviews, isEmpty);
        expect(app.peer.callsTo('statementDecide'), hasLength(1));
      },
    );
  });

  statementTest(
    'a stale decision, edit or publication is one recognizable failure, '
    'unlike other rejections, and is never resent',
    (tester, app) async {
      final operations = app.operations;
      final session = app.session;
      final writes = <String, Future<Object?> Function()>{
        'statementDecide': () async => await session.decide(
          revisionId: 'R-1',
          decision: 'declined',
          note: null,
        ),
        'statementEdit': () async => await operations.edit(
          statementId: 'S-1',
          baseRevisionId: 'R-1',
          text: _marias,
          submissionKey: 'key-1',
          requestId: null,
        ),
        'statementPublish': () async => await operations.publish(
          text: _alexs,
          submissionKey: 'key-2',
          statementId: 'S-1',
          baseRevisionId: 'R-1',
          requestId: null,
        ),
      };
      final stale = <Type>{};
      final other = <Type>{};
      for (final MapEntry(key: field, value: write) in writes.entries) {
        app.peer.answers[field] = (_) => throw const PeerRejection(1008);
        stale.add((await app.failureOf(write)).runtimeType);
        await app.settle();
        expect(app.peer.callsTo(field), hasLength(1), reason: field);

        app.peer.answers[field] = (_) => throw const PeerRejection(1000);
        other.add((await app.failureOf(write)).runtimeType);
        await app.settle();
        expect(app.peer.callsTo(field), hasLength(2), reason: field);
      }
      expect(stale, hasLength(1), reason: 'The same failure for all three');
      expect(other, isNot(contains(stale.single)));
    },
  );

  group('When the signed-in account changes', () {
    const ownWords = 'Own words of account A.';
    const pendingWords = 'Pending words about account A.';

    void answerPerAccount(StatementApp app) {
      app.peer
        ..answers['statementProfileList'] = ((call) => [
          if (call.account == accountA.id) _linked else _own,
        ])
        ..answers['statementOwnList'] = ((call) => [
          if (call.account == accountA.id)
            ownRow('a', text: ownWords)
          else
            ownRow('b', text: 'Own words of account B.'),
        ])
        ..answers['statementReviewList'] = (call) => [
          if (call.account == accountA.id)
            reviewRow('a', text: pendingWords)
          else
            reviewRow('b', text: 'Words about B.', subject: accountB),
        ];
    }

    Future<dynamic> loadAll(StatementApp app) async {
      final session = app.session;
      await app.openProfile();
      await app.valueOf(() async => await session.refreshOwnStatements());
      await app.valueOf(() async => await session.refreshReviews());
      expect(findWords(_marias), findsOneWidget);
      expect(wireFields(session.ownStatements, 'text'), [ownWords]);
      expect(wireFields(session.reviews, 'text'), [pendingWords]);
      return session;
    }

    statementTest(
      'everything of the previous one is gone and each account reads its own',
      (tester, app) async {
        answerPerAccount(app);
        final session = await loadAll(app);

        await app.switchTo(accountB);
        expect(session.ownStatements, isEmpty);
        expect(session.reviews, isEmpty);
        expect(findWords(_marias), findsNothing);
        expect(find.text(ownWords, skipOffstage: false), findsNothing);
        expect(findWords(maria.displayName), findsNothing);
        expect(findWords(_requestTitle), findsNothing);

        List<StatementCall> readsOf(Profile account) => [
          for (final call in app.peer.callsTo('statementProfileList'))
            if (call.account == account.id) call,
        ];
        var before = readsOf(accountB).length;
        await app.openProfile();
        expect(readsOf(accountB).length, greaterThan(before));
        expect(findWords(_alexs), findsOneWidget);
        expect(findWords(_marias), findsNothing);
        await app.valueOf(() async => await session.refreshOwnStatements());
        await app.valueOf(() async => await session.refreshReviews());
        expect(wireFields(session.ownStatements, 'revisionId'), ['R-b']);
        expect(wireFields(session.reviews, 'revisionId'), ['R-b']);

        await app.closeProfile();
        await app.switchTo(accountA);
        expect(session.ownStatements, isEmpty);
        expect(session.reviews, isEmpty);
        before = readsOf(accountA).length;
        await app.openProfile();
        expect(readsOf(accountA).length, greaterThan(before));
        expect(findWords(_marias), findsOneWidget);
        expect(findWords(_alexs), findsNothing);
      },
    );

    statementTest('nothing is left after signing out', (tester, app) async {
      answerPerAccount(app);
      final session = await loadAll(app);

      await app.signOut();
      expect(session.ownStatements, isEmpty);
      expect(session.reviews, isEmpty);
      expect(findWords(_marias), findsNothing);
      expect(find.text(ownWords, skipOffstage: false), findsNothing);
      expect(findWords(maria.displayName), findsNothing);
      expect(findWords(_requestTitle), findsNothing);
    });

    for (final (change, leave)
        in <(String, Future<void> Function(StatementApp))>[
          ('another account signs in', (app) => app.switchTo(accountB)),
          ('the account signs out', (app) => app.signOut()),
        ]) {
      statementTest(
        'an answer that arrives after $change is ignored',
        (tester, app) async {
          final session = app.session;
          final gate = Completer<void>();
          Future<Object?> Function(StatementCall) late(Object? row) =>
              (call) async {
                if (call.account != accountA.id) return const <Object?>[];
                await gate.future;
                return [row];
              };
          app.peer
            ..answers['statementProfileList'] = late(_linked)
            ..answers['statementOwnList'] = late(ownRow('a', text: ownWords))
            ..answers['statementReviewList'] = late(
              reviewRow('a', text: pendingWords),
            );
          await app.openProfile();
          await app.begin(() async => await session.refreshOwnStatements());
          await app.begin(() async => await session.refreshReviews());
          for (final field in [
            'statementProfileList',
            'statementOwnList',
            'statementReviewList',
          ]) {
            await app.until(
              '$field is under way',
              () => app.peer.callsTo(field).isNotEmpty,
            );
          }

          await leave(app);
          gate.complete();
          await app.settle();

          expect(session.ownStatements, isEmpty);
          expect(session.reviews, isEmpty);
          expect(findWords(_marias), findsNothing);
          expect(findWords(_requestTitle), findsNothing);
        },
      );
    }
  });

  statementTest(
    'only my outgoing card appears on the profile; all private text stays '
    'out of the shared cache',
    (tester, app) async {
      const pending = 'Pending: Vera is patient.';
      const mine = 'Own: Alex is generous.';
      const reviewed = 'Reviewed: Alex is punctual.';
      const received = 'Received note: thank you, Vera.';
      const sentNote = 'Sent note: please leave out my job.';
      const private = [pending, mine, reviewed, received, sentNote];
      app.peer.answers
        ..['statementProfileList'] = ((_) => [_named])
        ..['statementReviewList'] = ((_) => [reviewRow('p', text: pending)])
        ..['statementReviewDetail'] = ((_) => reviewRow('p', text: pending))
        ..['statementOwnList'] = ((_) => [ownRow('m', text: mine)])
        ..['statementResponseDetail'] = (_) => {
          '__typename': 'v2_StatementResponse',
          'revisionId': 'R-m',
          'subjectId': alex.id,
          'text': reviewed,
          'decision': 'declined',
          'note': received,
        };

      final previousObserver = Bloc.observer;
      final profileStates = _NewCubitStates();
      Bloc.observer = profileStates;
      try {
        await app.openProfile();
        expect(findWords(_marias), findsOneWidget);
        expect(profileStates.states.join(), contains(alex.displayName));

        final session = app.session;
        final operations = app.operations;
        final reads = <String, Future<Object?> Function()>{
          'statementReviewList': () async => await session.refreshReviews(),
          'statementReviewDetail': () async =>
              await operations.reviewDetail(revisionId: 'R-p'),
          'statementOwnList': () async => await session.refreshOwnStatements(),
          'statementResponseDetail': () async =>
              await operations.responseDetail(responseId: 'response-1'),
        };
        for (final MapEntry(key: field, value: read) in reads.entries) {
          await app.valueOf(read);
          final before = app.peer.callsTo(field).length;
          expect(before, greaterThan(0), reason: field);
          await app.valueOf(read);
          expect(
            app.peer.callsTo(field).length,
            greaterThan(before),
            reason: '$field is asked of the server each time',
          );
        }
        expect(wireFields(session.reviews, 'text'), [pending]);
        expect(wireFields(session.ownStatements, 'text'), [mine]);
        await app.valueOf(
          () async => await session.decide(
            revisionId: 'R-p',
            decision: 'declined',
            note: sentNote,
          ),
        );
        expect(
          app.peer.callsTo('statementDecide').single.args['note'],
          sentNote,
        );
        await app.settle();
      } finally {
        Bloc.observer = previousObserver;
      }

      final seenByProfile = [
        ...profileStates.states,
        ...textsOnScreen(tester),
      ].join('\n');
      expect(seenByProfile, contains(mine));
      for (final text in [pending, reviewed, received, sentNote]) {
        expect(seenByProfile, isNot(contains(text)));
      }

      final cache = await app.sharedCacheContents();
      for (final text in private) {
        expect(cache, isNot(contains(text)), reason: 'In the shared cache');
      }

      // Every request that carried private text, as the client sent it.
      final sent = {
        for (final call in app.peer.calls)
          if (call.field != 'statementProfileList') call.body: call,
      }.values.toList();
      expect(
        {for (final call in sent) call.field},
        containsAll({
          'statementReviewList',
          'statementReviewDetail',
          'statementOwnList',
          'statementResponseDetail',
          'statementDecide',
        }),
      );
      for (final call in sent) {
        expect(
          await app.cachedAnswerTo(call),
          isNull,
          reason: '${call.field} is in the shared cache',
        );
      }
      // Both checks do find these answers once they are stored.
      for (final call in sent) {
        await app.storeAnswerTo(call);
        expect(
          await app.cachedAnswerTo(call),
          isNotNull,
          reason: 'The lookup of ${call.field} cannot find anything',
        );
      }
      final filledCache = await app.sharedCacheContents();
      for (final text in private) {
        expect(filledCache, contains(text), reason: 'The scan misses text');
      }
    },
  );
}
