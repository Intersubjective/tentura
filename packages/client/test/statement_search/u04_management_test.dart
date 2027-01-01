// Managing statements in Settings: what others published about the account,
// what it wrote about itself and about other people.
//
// The whole app runs from its address to the server's answer and back to the
// screen; only the transport is faked. Everything is found by the words of
// the localization catalogs, and rows by their statement text.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../support/a11y_spoken.dart';
import '../support/fake_app_navigator.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _statementsPath = '/settings/statements';
const _retiredPath = '/settings/routing-mute';
const _signInPath = '/sign/in';

const _general = 1000;
const _notFound = 1002;
const _stale = 1008;

const _selfText = 'I repair bicycles on Sundays.\nAsk me about old frames.';
const _othersText = 'Vera explains tax forms patiently.\nShe draws diagrams.';
const _writtenText = 'Alex restored our backups.\nTwice, at night.';
const _reworded = '  Alex restored our backups three times.\nAll at night. ';

const _requests = [
  (id: 'Brequest00001', title: 'Move the database'),
  (id: 'Brequest00002', title: 'Zinc roof repair'),
];

final _title = RegExp(r'^Statements$');
final _manage = RegExp(r'^Manage statements$');
final _aboutMe = RegExp(r'^About me$');
final _writtenByMe = RegExp(r'^Written by me$');
final _approvedByYou = RegExp(r'^Approved by you$');
final _remove = RegExp(r'^Remove from profile$');
final _report = RegExp(r'^Report statement$');
final _edit = RegExp(r'^Edit$');
final _withdraw = RegExp(r'^Withdraw$');
final _submitted = RegExp(r'^Pending review$');
final _editTitle = RegExp(r'^Edit your statement$');
final _relatedRequests = RegExp(r'^Related Requests$');
final _noLink = RegExp(r'^Continue without a link$');
final _unlink = RegExp(
  r'^Remove( the| this)?( link| request)?$',
  caseSensitive: false,
);
final _cancel = RegExp(r'^Cancel$');
final _rowActions = [_edit, _withdraw, _remove, _report];

/// A pending card must not imply a delivery, read receipt or decision.
final _deliveryWords = {
  _en: RegExp(
    r'deliver|\bseen\b|\bread\b|approv|declin|reject|block|'
    'visib|hidden|wait',
    caseSensitive: false,
  ),
  _ru: RegExp(
    'доставл|просмотр|прочит|ожида|ждёт|одобр|отклон|блокир|скрыт|видим',
    caseSensitive: false,
  ),
};

/// The server's statements of [accountA]. An edit is checked against the
/// current revision, and what is gone cannot be changed.
class _Server {
  _Server(this._app) {
    _app.peer.answers.addAll({
      'statementOwnList': (call) => _isOwner(call) ? [...own] : const [],
      // The server leaves the caller out of every profile it lists.
      'statementProfileList': (_) => const <Object?>[],
      'statementReviewList': (call) =>
          _isOwner(call) ? [...others, ...reviews] : const [],
      'statementSharedRequests': (_) => [
        for (final request in _requests)
          {
            '__typename': 'v2_StatementRequest',
            'id': request.id,
            'title': request.title,
          },
      ],
      'statementEdit': _revise,
      'statementPublish': _revise,
      'statementWithdraw': (call) =>
          _take(own, 'statementId', call.args['statementId']),
      'statementRemove': (call) =>
          _take(others, 'revisionId', call.args['revisionId']),
    });
  }

  final StatementApp _app;

  /// In the order of the server's own list.
  final own = <Map<String, Object?>>[];
  final others = <Map<String, Object?>>[];
  final reviews = <Map<String, Object?>>[];
  int _revisions = 0;

  static bool _isOwner(StatementCall call) => call.account == accountA.id;

  void writeSelf([String id = 'self', String text = _selfText]) => own.add(
    ownRow(id, subject: accountA, text: text, status: 'published'),
  );

  void write(
    String id,
    String text, {
    Profile subject = alex,
    ({String id, String title})? request,
  }) => own.add({
    ...ownRow(id, subject: subject, text: text),
    'requestId': request?.id,
    'requestTitle': request?.title,
  });

  void approve(String id, String text, {Profile author = maria}) => others.add(
    reviewRow(id, author: author, text: text, decision: 'approved'),
  );

  /// Replaces the wording of [id], as an edit on another device does.
  /// Returns the new revision.
  String reword(
    String id,
    String text, {
    ({String id, String title})? request,
  }) {
    final index = own.indexWhere((row) => row['statementId'] == 'S-$id');
    final revision = 'R-$id-${++_revisions}';
    own[index] = {
      ...own[index],
      if (own[index]['decision'] == 'approved') ...{
        'earlierPublishedRevisionId': own[index]['revisionId'],
        'decision': null,
      },
      'revisionId': revision,
      'text': text,
      'requestId': request?.id,
      'requestTitle': request?.title,
    };
    return revision;
  }

  Object _revise(StatementCall call) {
    final row = own.where(
      (row) => row['statementId'] == call.args['statementId'],
    );
    if (row.isEmpty) throw const PeerRejection(_notFound);
    if (row.single['revisionId'] != call.args['baseRevisionId']) {
      throw const PeerRejection(_stale);
    }
    final revision = reword(
      (row.single['statementId']! as String).substring(2),
      call.args['text']! as String,
      request: _requests
          .where((request) => request.id == call.args['requestId'])
          .firstOrNull,
    );
    final saved = own.singleWhere((row) => row['revisionId'] == revision);
    return {
      '__typename': 'v2_StatementReceipt',
      for (final field in [
        'statementId',
        'revisionId',
        'subjectId',
        'submittedAt',
        'expiresAt',
      ])
        field: saved[field],
      'receipt': saved['status'],
    };
  }

  static bool _take(
    List<Map<String, Object?>> rows,
    String field,
    Object? value,
  ) {
    final before = rows.length;
    rows.removeWhere((row) => row[field] == value);
    if (rows.length == before) throw const PeerRejection(_notFound);
    return true;
  }
}

/// A statement of the account itself, and how a new wording is sent.
enum _Own {
  self(_selfText, 'statementPublish', r'^Publish$'),
  named(_writtenText, 'statementEdit', r'^Send for approval$');

  const _Own(this.text, this.mutation, this._send);

  final String text;
  final String mutation;
  final String _send;

  RegExp get send => RegExp(_send);
  String get statementId => 'S-$name';
  String get revisionId => 'R-$name';
  String get description => this == self ? 'about me' : 'about another person';
}

/// One person on the statement management page.
class _Manager {
  _Manager(this.tester, this.app, {this.locale = _en}) : server = _Server(app);

  final WidgetTester tester;
  final StatementApp app;
  final Locale locale;
  final _Server server;

  void seedOwn() {
    server
      ..writeSelf()
      ..write('named', _writtenText);
  }

  Future<void> open() async {
    await app.openAt(_statementsPath, locale: locale);
    expectOpen();
  }

  void expectOpen() =>
      expect(label(_title), findsOneWidget, reason: 'The Statements page');

  /// Opens the page on the list that holds [own].
  Future<void> openFor(_Own own) async {
    await open();
    if (own == _Own.named) await showWritten();
  }

  Future<void> showWritten() => press(label(_writtenByMe));

  /// A self-description may be labelled like the choice above it.
  Future<void> showAboutMe() => press(label(_aboutMe).first);

  Finder label(RegExp english) => onTopRoute(findMessage(english, locale));

  Finder words(String text) => onTopRoute(findWords(text));

  /// The first [action] at or below the statement [text].
  Finder actionOf(String text, RegExp action) {
    final top = tester.getTopLeft(words(text)).dy;
    final below = [
      for (final element in label(action).evaluate())
        if (tester.getCenter(_only(element)).dy >= top) element,
    ]..sort((a, b) => _y(a).compareTo(_y(b)));
    expect(below, isNotEmpty, reason: '${action.pattern} of "$text"');
    return _only(below.first);
  }

  double _y(Element element) => tester.getCenter(_only(element)).dy;

  static Finder _only(Element element) =>
      find.byElementPredicate((other) => identical(other, element));

  Finder get field => onTopRoute(find.byType(EditableText));

  String get draft => tester.widget<EditableText>(field).controller.text;

  Future<void> type(String text) async {
    await tester.enterText(field, text);
    await tester.pump();
  }

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle();
  }

  /// Presses [target] and returns what was not on screen before.
  Future<List<String>> pressAndRead(Finder target) async {
    final before = textsOnScreen(tester);
    await press(target);
    return textsBeyond(textsOnScreen(tester), before);
  }

  /// Until a passing message, like a snack bar, is gone.
  Future<void> letMessagesPass() => app.settle(rounds: 160);

  Future<void> edit(String text) async {
    await press(actionOf(text, _edit));
    expect(field, findsOneWidget, reason: 'The composer');
  }

  Future<void> discardDraft() async {
    await press(label(_cancel));
    final prompt = find.byType(TenturaConfirmDialog);
    expect(prompt, findsOneWidget, reason: 'An unsent text is not dropped');
    await press(
      find.descendant(
        of: prompt,
        matching: find.text(
          tester.widget<TenturaConfirmDialog>(prompt).confirmLabel!,
        ),
      ),
    );
    expectComposerClosed();
  }

  void expectComposerClosed() =>
      expect(find.byType(EditableText), findsNothing);

  Future<void> chooseRequest(String title, {String? instead}) async {
    await press(label(_relatedRequests));
    if (instead != null && label(_noLink).evaluate().isEmpty) {
      await press(words(instead));
    }
    expect(label(_noLink), findsOneWidget, reason: 'The picker');
    await press(words(title));
  }

  /// The button that carries out what the open question asks about.
  Finder get confirm => find.ancestor(
    of: label(RegExp(r'\b(remove|withdraw)\b', caseSensitive: false)),
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );

  /// Asks for [action] on the row [text], which must be quoted whole.
  Future<void> ask(String text, RegExp action) async {
    final sent = writes.length;
    await press(actionOf(text, action));
    expect(label(_title), findsNothing, reason: 'A question over the page');
    expect(words(text), findsOneWidget, reason: 'The exact text');
    expectUncut(words(text));
    expect(confirm, findsOneWidget);
    expect(writes, hasLength(sent), reason: 'Nothing is sent before consent');
  }

  void expectUncut(Finder text) {
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.didExceedMaxLines, isFalse);
  }

  /// Statement mutations only.
  List<StatementCall> get writes => [
    for (final call in app.peer.calls)
      if (!call.field.endsWith('List') &&
          !call.field.endsWith('Detail') &&
          call.field != 'statementSharedRequests')
        call,
  ];

  /// An argument sent as null and one left out are the same to the server.
  void expectOnlyWrite(String field, Map<String, Object?> args) {
    Map<String, Object?> given(Map<String, Object?> all) => {
      for (final MapEntry(:key, :value) in all.entries) key: ?value,
    };
    expect([for (final call in writes) call.field], [field]);
    expect(given(writes.single.args), given(args));
    expect(writes.single.account, accountA.id);
  }

  /// Every way in which the app learns that it may have missed something.
  Future<void> catchUp([
    List<RealtimeCatchUpReason> reasons = const [
      RealtimeCatchUpReason.appResumed,
      RealtimeCatchUpReason.webVisibilityRestored,
      RealtimeCatchUpReason.webSocketReconnected,
    ],
  ]) async {
    for (final reason in reasons) {
      app.realtime.emitCatchUp(accountId: accountA.id, reason: reason);
    }
    await app.settle(rounds: 40);
  }

  /// Written or spoken, on any route.
  void expectNowhere(Iterable<String> texts) {
    final shown = [...textsOnScreen(tester), ...spokenNodes()].join('\n');
    for (final text in texts) {
      expect(shown, isNot(contains(text)));
    }
  }

  /// [texts] are interface copy that reports a problem and is in plain view.
  void expectProblemShown(List<String> texts) {
    expect(texts, isNotEmpty, reason: 'The failure is shown');
    expect(
      find.text(texts.first, findRichText: true).hitTestable(),
      findsWidgets,
      reason: 'and nothing covers it',
    );
    expectCatalogCopy(texts);
  }

  void expectCatalogCopy(
    Iterable<String> texts, [
    Iterable<String> data = const [],
  ]) {
    final copy = StatementCopy(locale);
    for (final text in texts) {
      // The day of a submission is formatted, not translated.
      if (RegExp(r'\b20\b').hasMatch(text)) continue;
      expect(
        copy.knows(text, data),
        isTrue,
        reason: 'Not in the ${locale.languageCode} catalog: $text',
      );
    }
  }
}

/// Declares a test of the page, with a screen reader on.
void _managementTest(
  String description,
  Future<void> Function(WidgetTester tester, _Manager manager) body, {
  Locale locale = _en,
}) => statementTest(description, (tester, app) async {
  final semantics = tester.ensureSemantics();
  try {
    await body(tester, _Manager(tester, app, locale: locale));
  } finally {
    semantics.dispose();
  }
});

void main() {
  for (final locale in [_ru, _en]) {
    _managementTest(
      'Editing an approved card requests reapproval and labels the older public version ($locale)',
      (tester, manager) async {
        tester.view.physicalSize = const Size(375, 667);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        manager.server.write('named', _writtenText);
        manager.server.own.single['decision'] = 'approved';
        await manager.openFor(_Own.named);
        await manager.edit(_writtenText);
        expect(manager.draft, _writtenText);
        expect(
          find.textContaining(
            locale == _ru
                ? 'получит изменения на одобрение'
                : 'will receive your changes for approval',
          ),
          findsOneWidget,
        );
        await manager.type(_reworded);
        await manager.press(manager.label(_Own.named.send));
        manager.expectComposerClosed();
        expect(
          manager.writes.single.args['baseRevisionId'],
          _Own.named.revisionId,
        );
        expect(
          find.textContaining(
            locale == _ru
                ? 'В профиле показана прежняя версия'
                : 'An earlier version is on the profile',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      locale: locale,
    );
  }
  group('The retired address of the tag switches', () {
    for (final (moment, open)
        in <(String, Future<void> Function(StatementApp))>[
          ('on a cold start', (app) => app.openAt(_retiredPath)),
          (
            'while the app is running',
            (app) async {
              await app.openAt('/settings');
              await app.followLink(_retiredPath);
            },
          ),
        ]) {
      _managementTest('leads to Statements $moment', (tester, manager) async {
        manager.seedOwn();
        await open(manager.app);

        manager.expectOpen();
        expect(manager.words(_selfText), findsOneWidget);
        expect(manager.app.address, _statementsPath);
        expect(find.byType(Switch), findsNothing);
        expect(findWords('Tags others can give me'), findsNothing);
      });
    }

    _managementTest(
      'asks a signed-out person to sign in, names nobody and quotes nothing, '
      'and works once they are signed in',
      (tester, manager) async {
        final app = manager.app;
        manager.seedOwn();
        manager.server.approve('1', _othersText);
        await app.signOut();
        for (final open in [app.openAt, app.followLink]) {
          await open(_retiredPath);
          expect(app.address, _signInPath);
          expect(manager.label(_title), findsNothing);
          manager.expectNowhere([
            _selfText,
            _othersText,
            _writtenText,
            accountA.displayName,
            alex.displayName,
            maria.displayName,
          ]);
        }

        await app.switchTo(accountA);
        await app.followLink(_retiredPath);
        manager.expectOpen();
        expect(manager.words(_selfText), findsOneWidget);
      },
    );

    test('has no screen, state or operation left in the client', () {
      final retired = RegExp(
        'RoutingMuteScreen|RoutingMuteCubit|SetRoutingMute',
      );
      final generated = RegExp(r'/_g/|\.(gr|config)\.dart$');
      final sources = [
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              RegExp(r'\.(dart|graphql)$').hasMatch(file.path) &&
              !generated.hasMatch(file.path))
            file,
      ];
      expect(sources, isNotEmpty);
      expect([
        for (final file in sources)
          if (retired.hasMatch(file.readAsStringSync())) file.path,
      ], isEmpty);
    });
  });

  group('The own profile', () {
    for (final (having, seed) in <(String, void Function(_Server))>[
      ('no statements', (_) {}),
      ('statements', (server) => server.writeSelf()),
    ]) {
      _managementTest('with $having leads to the management page', (
        tester,
        manager,
      ) async {
        seed(manager.server);
        final navigator = FakeAppNavigator();
        GetIt.I.pushNewScope(
          init: (scope) => scope.registerSingleton<AppNavigator>(navigator),
        );
        await manager.app.openOwnProfile();
        expect(find.text('Add a statement'), findsOneWidget);

        await manager.press(manager.label(_manage));
        // By a path or by an intent of its own.
        expect(
          [for (final intent in navigator.intents) '$intent'.toLowerCase()],
          [contains('statements')],
        );
      });
    }

    for (final (change, act, before, after)
        in <(String, Future<void> Function(_Manager), String, String?)>[
          (
            'a self-description was edited',
            (manager) async {
              await manager.edit(_selfText);
              await manager.type('I also fix tandems.');
              await manager.press(manager.label(_Own.self.send));
            },
            _selfText,
            'I also fix tandems.',
          ),
          (
            'a self-description was withdrawn',
            (manager) async {
              await manager.ask(_selfText, _withdraw);
              await manager.press(manager.confirm);
            },
            _selfText,
            null,
          ),
          (
            'another person’s statement was removed',
            (manager) async {
              await manager.ask(_othersText, _remove);
              await manager.press(manager.confirm);
            },
            _othersText,
            null,
          ),
        ]) {
      _managementTest('is up to date on return after $change', (
        tester,
        manager,
      ) async {
        final app = manager.app;
        manager.seedOwn();
        manager.server.approve('1', _othersText);
        await app.openAt('/home/profile');
        expect(manager.words(before), findsOneWidget);

        await manager.press(manager.label(_manage));
        manager.expectOpen();
        await act(manager);
        await manager.letMessagesPass();
        await app.goBack();

        expect(app.address, '/home/profile');
        await app.until(
          'the old wording leaves the profile',
          () => manager.words(before).evaluate().isEmpty,
        );
        if (after != null) expect(manager.words(after), findsOneWidget);
        // What was not touched is still there.
        final kept = before == _selfText ? _othersText : _selfText;
        expect(manager.words(kept), findsOneWidget);
      });
    }
  });

  group('About me', () {
    _managementTest(
      'opens first and shows whole texts, each with its author and actions',
      (tester, manager) async {
        const second = 'I can lend a trailer.';
        const alexs = 'Vera found us a hall.';
        manager.seedOwn();
        manager.server
          ..writeSelf('self2', second)
          ..approve('1', _othersText)
          ..approve('2', alexs, author: alex);
        await manager.open();

        for (final text in [_selfText, second, _othersText, alexs]) {
          expect(manager.words(text), findsOneWidget, reason: text);
          manager.expectUncut(manager.words(text));
        }
        expect(manager.words(_writtenText), findsNothing);
        final heading = tester.getTopLeft(manager.label(_approvedByYou)).dy;
        for (final (text, author) in [(_othersText, maria), (alexs, alex)]) {
          expect(
            tester.getTopLeft(manager.words(text)).dy,
            greaterThan(heading),
          );
          expect(manager.words(author.displayName), findsOneWidget);
        }
        for (final action in _rowActions) {
          expect(
            manager.label(action),
            findsNWidgets(2),
            reason: action.pattern,
          );
        }
        for (final text in [_selfText, second]) {
          manager
            ..actionOf(text, _edit)
            ..actionOf(text, _withdraw);
        }
      },
    );

    _managementTest(
      'gives no sign of statements that await an answer or were declined',
      (tester, manager) async {
        manager.seedOwn();
        manager.server.approve('1', _othersText);
        await manager.open();
        final (texts, spoken) = (textsOnTopRoute(), spokenLines());

        const pending = Profile(id: 'Upending00001', displayName: 'Petra Lind');
        const declined = Profile(id: 'Udeclined0001', displayName: 'Dora Kim');
        manager.app.peer.people.addAll({
          pending.id: pending,
          declined.id: declined,
        });
        manager.server.reviews.addAll([
          reviewRow('7', text: 'Vera sings.', author: pending),
          reviewRow(
            '8',
            text: 'Vera paints.',
            author: declined,
            decision: 'declined',
          ),
        ]);
        // Something else changes as well, which shows that it was read again.
        manager.server.reword('self', 'I repair tandems.');
        await manager.catchUp();

        expect(manager.words('I repair tandems.'), findsOneWidget);
        String current(String text) =>
            text.replaceAll(_selfText, 'I repair tandems.');
        expect(textsOnTopRoute(), texts.map(current));
        expect(
          spokenLines().join('\n'),
          current(spoken.join('\n')),
        );
      },
    );
  });

  group('A list without statements says so, and one that failed says that', () {
    for (final (name, read, show, add)
        in <
          (
            String,
            String,
            Future<void> Function(_Manager),
            void Function(_Server),
          )
        >[
          (
            'About me',
            'statementReviewList',
            (_) async {},
            (server) => server.writeSelf(),
          ),
          (
            'Written by me',
            'statementOwnList',
            (manager) => manager.showWritten(),
            (server) => server.write('named', _writtenText),
          ),
        ]) {
      _managementTest('($name)', (tester, manager) async {
        final peer = manager.app.peer;
        final answer = peer.answers[read]!;
        peer.answers[read] = (_) => throw const PeerRejection(_general);
        await manager.open();
        await show(manager);
        await manager.letMessagesPass();

        List<String> beyondHeadings() => [
          for (final text in textsOnTopRoute())
            if (![
              _title,
              _aboutMe,
              _writtenByMe,
              _approvedByYou,
            ].any((heading) => heading.hasMatch(text)))
              text,
        ];
        void expectNoRows() {
          for (final action in _rowActions) {
            expect(manager.label(action), findsNothing);
          }
        }

        final retry = onTopRoute(findCopy(StatementCopy(_en).retry));
        final failed = beyondHeadings();
        expect(failed.length, greaterThan(1), reason: 'An error and a retry');
        expect(retry, findsOneWidget);
        expectNoRows();

        peer.answers[read] = answer;
        await manager.press(retry);
        await manager.letMessagesPass();
        final empty = beyondHeadings();
        expect(retry, findsNothing);
        expect(empty, isNotEmpty, reason: 'An empty message');
        expect(
          empty.where(failed.contains),
          isEmpty,
          reason: 'A failure does not read as an empty list',
        );
        manager.expectCatalogCopy([...failed, ...empty]);
        expectNoRows();

        add(manager.server);
        await manager.catchUp();
        expect(manager.label(_edit), findsOneWidget);
        expect(beyondHeadings().where(empty.contains), isEmpty);
      });
    }

    _managementTest(
      'leaves my own self-descriptions out of what I wrote about others',
      (
        tester,
        manager,
      ) async {
        manager.server.writeSelf();
        await manager.open();
        await manager.showWritten();
        expect(manager.words(_selfText), findsNothing);
        for (final action in _rowActions) {
          expect(manager.label(action), findsNothing);
        }
      },
    );
  });

  group('Removing what another person wrote', () {
    _managementTest('quotes it, and only consent removes that one', (
      tester,
      manager,
    ) async {
      const kept = 'Vera found us a hall.';
      manager.server
        ..approve('1', kept, author: alex)
        ..approve('2', _othersText);
      await manager.open();
      await manager.ask(_othersText, _remove);
      await manager.press(manager.label(_cancel));
      manager.expectOpen();
      expect(manager.words(_othersText), findsOneWidget);
      expect(manager.writes, isEmpty);

      await manager.ask(_othersText, _remove);
      await manager.press(manager.confirm);
      manager
        ..expectOnlyWrite('statementRemove', {'revisionId': 'R-2'})
        ..expectOpen();
      expect(findWords(_othersText), findsNothing);
      expect(manager.words(kept), findsOneWidget);
    });

    _managementTest(
      'that fails keeps the row, says so and is repeated only by hand',
      (tester, manager) async {
        manager.server.approve('1', _othersText);
        await manager.open();
        final answer = manager.app.peer.answers['statementRemove']!;
        manager.app.peer.answers['statementRemove'] = connectionLost;
        await manager.ask(_othersText, _remove);
        final problem = await manager.pressAndRead(manager.confirm);
        manager.expectProblemShown(problem);
        manager.app.peer.answers['statementRemove'] = answer;
        await manager.catchUp();
        await manager.letMessagesPass();
        expect(manager.writes, hasLength(1), reason: 'Nothing resends it');
        expect(manager.words(_othersText), findsOneWidget);

        await manager.ask(_othersText, _remove);
        final done = await manager.pressAndRead(manager.confirm);
        expect(manager.writes, hasLength(2));
        expect(findWords(_othersText), findsNothing);
        expect(problem.where(done.contains), isEmpty);
      },
    );

    _managementTest(
      'that the server no longer knows is not reported as done, and the row '
      'goes',
      (tester, manager) async {
        const gone = 'Vera found us a hall.';
        manager.server
          ..approve('1', _othersText)
          ..approve('2', gone, author: alex);
        await manager.open();
        await manager.ask(_othersText, _remove);
        final done = await manager.pressAndRead(manager.confirm);
        await manager.letMessagesPass();

        await manager.ask(gone, _remove);
        manager.server.others.clear();
        final refused = await manager.pressAndRead(manager.confirm);
        expect(refused.where(done.contains), isEmpty);
        await manager.app.until(
          'the refused row goes',
          () => findWords(gone).evaluate().isEmpty,
        );
        expect(
          [for (final call in manager.writes) call.args['revisionId']],
          ['R-1', 'R-2'],
        );
      },
    );
  });

  group('Reporting what another person wrote', () {
    final sent = RegExp('report[^.]* sent', caseSensitive: false);

    _managementTest('is confirmed and changes nothing', (
      tester,
      manager,
    ) async {
      manager.server
        ..approve('1', 'Vera found us a hall.', author: alex)
        ..approve('2', _othersText);
      await manager.open();
      final confirmation = await manager.pressAndRead(
        manager.actionOf(_othersText, _report),
      );

      manager.expectOnlyWrite('statementReport', {'revisionId': 'R-2'});
      expect(confirmation.join('\n'), matches(sent));
      await manager.catchUp();
      expect(manager.writes, hasLength(1));
      expect(manager.words(_othersText), findsOneWidget);
      expect(manager.words(maria.displayName), findsOneWidget);
      expect(manager.label(_remove), findsNWidgets(2));
    });

    _managementTest('that fails is not confirmed', (tester, manager) async {
      manager.server.approve('1', _othersText);
      manager.app.peer.answers['statementReport'] = connectionLost;
      await manager.open();
      final problem = await manager.pressAndRead(manager.label(_report));
      manager.expectProblemShown(problem);
      expect(problem.join('\n'), isNot(matches(sent)));
      await manager.catchUp();
      expect(manager.writes, hasLength(1));
      expect(manager.words(_othersText), findsOneWidget);
    });

    _managementTest('is not offered on my own words', (tester, manager) async {
      manager.server.writeSelf();
      await manager.open();
      expect(manager.words(_selfText), findsOneWidget);
      expect(findWords('Report'), findsNothing);
      expect(manager.label(_remove), findsNothing);
    });
  });

  group('Written by me', () {
    _managementTest(
      'lists my statements about others in server order with name, text, '
      'link, status and actions',
      (tester, manager) async {
        final rows = [
          ('3', 'Zoe’s cat came back thanks to Alex.', alex, null),
          ('1', _writtenText, maria, _requests[1]),
          ('2', 'Alex lent a drill.', alex, null),
        ];
        manager.server.writeSelf();
        for (final (id, text, subject, request) in rows) {
          manager.server.write(id, text, subject: subject, request: request);
        }
        await manager.open();
        await manager.showWritten();

        final tops = [
          for (final (_, text, _, _) in rows)
            tester.getTopLeft(manager.words(text)).dy,
        ];
        expect(tops, [...tops]..sort());
        expect(tops.toSet(), hasLength(rows.length));
        expect(manager.words(maria.displayName), findsOneWidget);
        expect(manager.words(alex.displayName), findsNWidgets(2));
        expect(manager.words(_requests[1].title), findsOneWidget);
        expect(manager.words(_requests[0].title), findsNothing);
        expect(manager.words('Pending review'), findsNWidgets(rows.length));
        expect(manager.label(_edit), findsNWidgets(rows.length));
        expect(manager.label(_withdraw), findsNWidgets(rows.length));
        expect(manager.words(_selfText), findsNothing);
      },
    );

    for (final locale in [_en, _ru]) {
      _managementTest(
        'reports pending without revealing delivery or read state and reads '
        'alike when the person is out of sight, in ${locale.languageCode}',
        locale: locale,
        (tester, manager) async {
          final app = manager.app;
          manager.server.write('named', _writtenText);

          Future<List<String>> visit() async {
            await app.followLink(_statementsPath);
            manager.expectOpen();
            await manager.showWritten();
            expect(manager.words(_writtenText), findsOneWidget);
            final texts = textsOnTopRoute();
            expect(
              texts,
              contains(locale == _en ? 'Pending review' : 'На рассмотрении'),
            );
            for (final line in [...texts, ...spokenLines()]) {
              expect(line, isNot(matches(_deliveryWords[locale]!)));
            }
            for (final action in [_edit, _withdraw]) {
              final data = tester
                  .getSemantics(manager.label(action))
                  .getSemanticsData();
              expect(data.flagsCollection.isEnabled, Tristate.isTrue);
            }
            return texts;
          }

          await app.openAt('/settings', locale: locale);
          final readable = await visit();
          await app.goBack();
          app.peer.people.remove(alex.id);
          final unreadable = await visit();

          manager.expectNowhere([alex.displayName, alex.id]);
          final name = textsBeyond(readable, unreadable);
          final neutral = textsBeyond(unreadable, readable);
          expect(name, [contains(alex.displayName)]);
          expect(neutral, hasLength(1), reason: 'Only the name differs');
          manager.expectCatalogCopy(neutral);
        },
      );
    }
  });

  group('Editing what I wrote about another person', () {
    _managementTest(
      'starts from the current text and link and explains the new approval',
      (tester, manager) async {
        manager.server.write('named', _writtenText, request: _requests[0]);
        await manager.openFor(_Own.named);
        await manager.edit(_writtenText);

        expect(manager.label(_editTitle), findsWidgets);
        expect(manager.draft, _writtenText);
        expect(manager.words(_requests[0].title), findsOneWidget);
        expect(manager.label(_Own.named.send), findsOneWidget);
        expect(manager.label(_Own.self.send), findsNothing);
        final sentences = textsOnTopRoute()
            .join('\n')
            .toLowerCase()
            .split(RegExp(r'[.\n]'));
        expect(
          sentences,
          isNot(
            contains(allOf(contains('search'), matches('remov|unpublish'))),
          ),
          reason: 'Unapproved text was never published',
        );
        expect(
          sentences,
          contains(
            allOf(
              contains(alex.displayName.toLowerCase()),
              contains('approv'),
              matches('new|again|edit|chang|version|wording|updat|revis'),
            ),
          ),
          reason: 'The person approves the new version',
        );
        expect(manager.writes, isEmpty);

        // Nothing was changed, so there is nothing to ask about.
        await manager.press(manager.label(_cancel));
        manager
          ..expectComposerClosed()
          ..expectOpen();
        expect(manager.words(_writtenText), findsOneWidget);
        expect(manager.writes, isEmpty);
      },
    );

    for (final (link, change, sent)
        in <
          (
            String,
            Future<void> Function(_Manager),
            ({String id, String title})?,
          )
        >[
          ('the kept link', (_) async {}, _requests[0]),
          (
            'another link',
            (manager) => manager.chooseRequest(
              _requests[1].title,
              instead: _requests[0].title,
            ),
            _requests[1],
          ),
          (
            'the link removed',
            (manager) => manager.press(manager.label(_unlink)),
            null,
          ),
        ]) {
      _managementTest('sends the exact new text with $link, once', (
        tester,
        manager,
      ) async {
        manager.server.write('named', _writtenText, request: _requests[0]);
        await manager.openFor(_Own.named);
        await manager.edit(_writtenText);
        await manager.type(_reworded);
        await change(manager);
        expect(manager.draft, _reworded);
        expect(manager.writes, isEmpty);
        await manager.press(manager.label(_Own.named.send));

        manager
          ..expectOnlyWrite('statementEdit', {
            'statementId': 'S-named',
            'baseRevisionId': 'R-named',
            'text': _reworded,
            'submissionKey': isA<String>().having(
              (key) => key.trim(),
              'key',
              isNotEmpty,
            ),
            'requestId': sent?.id,
          })
          ..expectComposerClosed();
        await manager.letMessagesPass();
        expect(manager.words(_reworded), findsOneWidget);
        expect(findWords(_writtenText), findsNothing);
        expect(manager.words('Pending review'), findsOneWidget);
        for (final request in _requests) {
          expect(
            manager.words(request.title),
            request == sent ? findsOneWidget : findsNothing,
          );
        }
      });
    }

    _managementTest(
      'is confirmed as submitted, word for word the same when the person has '
      'gone out of sight',
      (tester, manager) async {
        manager.server.write('named', _writtenText);
        await manager.openFor(_Own.named);

        Future<List<String>> confirmation(String from, String to) async {
          await manager.letMessagesPass();
          final before = textsOnScreen(tester);
          await manager.edit(from);
          await manager.type(to);
          await manager.press(manager.label(_Own.named.send));
          manager.expectComposerClosed();
          return textsBeyond(textsOnScreen(tester), [...before, to]);
        }

        final visible = await confirmation(_writtenText, 'Alex lent a drill.');
        final words = visible.join('\n');
        expect(words.toLowerCase(), contains('submitted'));
        expect(words, isNot(matches(_deliveryWords[_en]!)));

        await manager.letMessagesPass();
        manager.app.peer.people.remove(alex.id);
        await manager.catchUp();
        final hidden = await confirmation(
          'Alex lent a drill.',
          'Alex lent two drills.',
        );
        expect(hidden, visible);
        expect(manager.writes, hasLength(2));
      },
    );
  });

  group('Editing what I wrote about myself', () {
    _managementTest(
      'publishes the new wording in place of the old, with nobody’s approval',
      (tester, manager) async {
        const wording = ' I repair tandems.\nAnd unicycles. ';
        manager.server.writeSelf();
        await manager.open();
        await manager.edit(_selfText);
        expect(manager.draft, _selfText);
        expect(manager.label(_Own.self.send), findsOneWidget);
        expect(manager.label(_Own.named.send), findsNothing);
        expect(
          textsOnTopRoute().join('\n').toLowerCase(),
          isNot(contains('approv')),
        );
        await manager.type(wording);
        final confirmation = await manager.pressAndRead(
          manager.label(_Own.self.send),
        );

        manager
          ..expectOnlyWrite('statementPublish', {
            'statementId': 'S-self',
            'baseRevisionId': 'R-self',
            'text': wording,
            'submissionKey': isA<String>().having(
              (key) => key.trim(),
              'key',
              isNotEmpty,
            ),
          })
          ..expectComposerClosed();
        expect(
          confirmation.join('\n').toLowerCase(),
          isNot(contains('approv')),
        );
        expect(manager.words(wording), findsOneWidget);
        expect(findWords(_selfText), findsNothing);
      },
    );
  });

  for (final own in _Own.values) {
    group('An edit of a statement ${own.description}', () {
      _managementTest(
        'that is not received stays and is repeated unchanged only by hand',
        (tester, manager) async {
          final linked = own == _Own.named;
          manager.server
            ..writeSelf()
            ..write('named', _writtenText, request: _requests[0]);
          await manager.openFor(own);
          final answer = manager.app.peer.answers[own.mutation]!;
          manager.app.peer.answers[own.mutation] = connectionLost;
          await manager.edit(own.text);
          await manager.type(_reworded);
          manager.expectProblemShown(
            await manager.pressAndRead(manager.label(own.send)),
          );
          manager.app.peer.answers[own.mutation] = answer;
          await manager.catchUp();
          expect(manager.writes, hasLength(1), reason: 'Nothing resends it');
          expect(manager.draft, _reworded);
          if (linked) {
            expect(manager.words(_requests[0].title), findsOneWidget);
          }

          await manager.press(manager.label(own.send));
          expect(manager.writes, hasLength(2));
          expect(manager.writes.last.field, own.mutation);
          expect(manager.writes.last.args, manager.writes.first.args);
          manager.expectComposerClosed();
          expect(manager.words(_reworded), findsOneWidget);
        },
      );

      _managementTest(
        'that was overtaken on another device keeps the draft, and the next '
        'one starts from the current wording',
        (tester, manager) async {
          const elsewhere = 'Reworded on another device.';
          manager.seedOwn();
          await manager.openFor(own);
          await manager.edit(own.text);
          await manager.type(_reworded);
          final current = manager.server.reword(own.name, elsewhere);
          final message = [
            for (final text in await manager.pressAndRead(
              manager.label(own.send),
            ))
              if (RegExp(r'\bchanged\b', caseSensitive: false).hasMatch(text))
                text,
          ];
          expect(message, isNotEmpty, reason: 'The statement has changed');
          expect(
            find.text(message.first, findRichText: true).hitTestable(),
            findsWidgets,
            reason: 'and nothing covers the message',
          );
          await manager.catchUp();
          expect(manager.draft, _reworded);
          expect(manager.writes, hasLength(1), reason: 'Nothing resends it');

          await manager.discardDraft();
          expect(manager.words(elsewhere), findsOneWidget);
          expect(findWords(own.text), findsNothing);
          await manager.edit(elsewhere);
          expect(manager.draft, elsewhere);
          await manager.type(_reworded);
          await manager.press(manager.label(own.send));
          expect(
            [for (final call in manager.writes) call.args['baseRevisionId']],
            [own.revisionId, current],
          );
          expect(manager.words(_reworded), findsOneWidget);
        },
      );
    });
  }

  group('Withdrawing', () {
    for (final (what, own, blocked) in [
      ('what I wrote about myself', _Own.self, false),
      ('what I wrote about another person', _Own.named, false),
      ('what I wrote about a person I can no longer see', _Own.named, true),
    ]) {
      _managementTest('$what quotes it, and only consent sends it', (
        tester,
        manager,
      ) async {
        void expectAnonymous() {
          if (blocked) manager.expectNowhere([alex.displayName, alex.id]);
        }

        manager.seedOwn();
        if (blocked) manager.app.peer.people.remove(alex.id);
        await manager.openFor(own);
        expectAnonymous();
        await manager.ask(own.text, _withdraw);
        expectAnonymous();
        if (blocked) {
          for (final text in textsOnTopRoute()) {
            expect(text, isNot(matches(_deliveryWords[_en]!)));
          }
        }
        await manager.press(manager.label(_cancel));
        expect(manager.words(own.text), findsOneWidget);
        expect(manager.writes, isEmpty);

        await manager.ask(own.text, _withdraw);
        await manager.press(manager.confirm);
        manager
          ..expectOnlyWrite('statementWithdraw', {
            'statementId': own.statementId,
          })
          ..expectOpen();
        expect(findWords(own.text), findsNothing);
        expectAnonymous();
      });

      _managementTest('$what keeps the row when it fails', (
        tester,
        manager,
      ) async {
        manager.seedOwn();
        if (blocked) manager.app.peer.people.remove(alex.id);
        manager.app.peer.answers['statementWithdraw'] = connectionLost;
        await manager.openFor(own);
        await manager.ask(own.text, _withdraw);
        manager.expectProblemShown(await manager.pressAndRead(manager.confirm));
        await manager.catchUp();
        expect(manager.writes, hasLength(1), reason: 'Nothing resends it');
        expect(manager.words(own.text), findsOneWidget);
      });
    }
  });

  group('With the page open', () {
    for (final reason in [
      RealtimeCatchUpReason.appResumed,
      RealtimeCatchUpReason.webVisibilityRestored,
      RealtimeCatchUpReason.webSocketReconnected,
    ]) {
      _managementTest(
        'changes made on another device show in both lists (${reason.name})',
        (tester, manager) async {
          const goneSelf = 'I can lend a trailer.';
          const goneWritten = 'Alex lent a drill.';
          manager.seedOwn();
          manager.server
            ..writeSelf('self2', goneSelf)
            ..write('named2', goneWritten)
            ..approve('1', _othersText);
          await manager.open();
          await manager.showWritten();
          expect(manager.words(goneWritten), findsOneWidget);
          await manager.showAboutMe();
          expect(manager.words(goneSelf), findsOneWidget);

          manager.server
            ..own.removeWhere(
              (row) => const {goneSelf, goneWritten}.contains(row['text']),
            )
            ..others.clear()
            ..reword('self', 'I repair tandems.')
            ..reword('named', 'Alex restored everything.');
          await manager.catchUp([reason]);

          expect(manager.words('I repair tandems.'), findsOneWidget);
          for (final gone in [_selfText, goneSelf, _othersText]) {
            expect(findWords(gone), findsNothing, reason: gone);
          }
          await manager.showWritten();
          expect(manager.words('Alex restored everything.'), findsOneWidget);
          for (final gone in [_writtenText, goneWritten]) {
            expect(findWords(gone), findsNothing, reason: gone);
          }
          expect(manager.writes, isEmpty);
        },
      );
    }

    for (final (open, act) in <(String, Future<void> Function(_Manager))>[
      (
        'an edit about another person',
        (manager) async {
          await manager.showWritten();
          await manager.edit(_writtenText);
          await manager.type(_reworded);
        },
      ),
      (
        'an edit about myself',
        (manager) async {
          await manager.edit(_selfText);
          await manager.type(_reworded);
        },
      ),
      ('a removal question', (manager) => manager.ask(_othersText, _remove)),
      (
        'a withdrawal question',
        (manager) async {
          await manager.showWritten();
          await manager.ask(_writtenText, _withdraw);
        },
      ),
    ]) {
      _managementTest('another account signing in closes $open unsent', (
        tester,
        manager,
      ) async {
        manager.seedOwn();
        manager.server.approve('1', _othersText);
        await manager.open();
        await act(manager);

        await manager.app.switchTo(accountB);
        await manager.app.settle();
        manager
          ..expectComposerClosed()
          ..expectNowhere([
            _selfText,
            _othersText,
            _writtenText,
            _reworded,
            alex.displayName,
            maria.displayName,
          ]);
        expect(find.byType(TenturaConfirmDialog), findsNothing);
        expect(manager.confirm, findsNothing);
        expect(manager.writes, isEmpty);
      });
    }
  });

  for (final locale in [_en, _ru]) {
    group('On a 375x667 phone, in ${locale.languageCode},', () {
      const longName = 'Maximiliana Konstantinopolskaya-Featherstonehaugh';
      const longTitle =
          'Move the community library catalogue to a new server before the '
          'winter opening hours begin';
      final longText = List.generate(
        40,
        (line) => 'Line $line: every table was checked with me.',
      ).join('\n');
      final data = [longText, longTitle, longName];

      void phoneTest(
        String description,
        Future<void> Function(WidgetTester tester, _Manager manager) body,
      ) => _managementTest(description, locale: locale, (
        tester,
        manager,
      ) async {
        tester.view.physicalSize = smallPhone;
        for (final person in [alex, maria]) {
          manager.app.peer.people[person.id] = person.copyWith(
            displayName: longName,
          );
        }
        await body(tester, manager);
        expect(tester.takeException(), isNull);
      });

      /// Scrolls the topmost route until [target] is built.
      Future<void> reveal(WidgetTester tester, Finder target) async {
        ScrollPosition? page() => tester
            .stateList<ScrollableState>(onTopRoute(find.byType(Scrollable)))
            .where(
              (state) =>
                  axisDirectionToAxis(state.axisDirection) == Axis.vertical &&
                  state.position.maxScrollExtent > 0,
            )
            .firstOrNull
            ?.position;
        page()?.jumpTo(0);
        await tester.pump();
        while (target.evaluate().isEmpty) {
          final position = page();
          if (position == null || position.pixels >= position.maxScrollExtent) {
            fail('$target is not on the page');
          }
          position.jumpTo(
            math.min(position.pixels + 200, position.maxScrollExtent),
          );
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
      }

      /// Both ends of the only [text] can be scrolled into view.
      Future<void> expectReadable(WidgetTester tester, String text) async {
        final target = onTopRoute(findWords(text));
        await reveal(tester, target);
        expect(target, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(target).didExceedMaxLines,
          isFalse,
        );
        final scrollable = Scrollable.maybeOf(
          tester.element(target),
          axis: Axis.vertical,
        );
        expect(scrollable, isNotNull, reason: 'Longer than the screen');
        for (final (alignment, edge) in [
          (0.0, (Rect rect) => rect.top),
          (1.0, (Rect rect) => rect.bottom),
        ]) {
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: alignment,
          );
          await tester.pump();
          final box = scrollable!.context.findRenderObject()! as RenderBox;
          final window = (box.localToGlobal(Offset.zero) & box.size).intersect(
            Offset.zero & smallPhone,
          );
          expect(
            edge(tester.getRect(target)),
            inInclusiveRange(window.top - 1, window.bottom + 1),
          );
        }
        final rect = tester.getRect(target);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(smallPhone.width));
      }

      /// [target] can be brought above the [keyboard], hit there on 48 px,
      /// and has a name from the catalog.
      Future<void> expectUsable(
        WidgetTester tester,
        _Manager manager,
        Finder target, {
        double keyboard = 0,
      }) async {
        await reveal(tester, target);
        expect(target, findsOneWidget);
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(target.hitTestable(), findsOneWidget, reason: '$target');
        final centre = tester.getCenter(target).dy;
        const half = kMinInteractiveDimension / 2;
        expect(centre - half, greaterThanOrEqualTo(0), reason: '$target');
        expect(
          centre + half,
          lessThanOrEqualTo(smallPhone.height - keyboard),
          reason: '$target',
        );
        final node = tester.getSemantics(target);
        expect(
          node.rect.height,
          greaterThanOrEqualTo(kMinInteractiveDimension),
          reason: '$target',
        );
        final names = [
          for (final name in spokenTextOf(node).split('\n'))
            if (name.trim().isNotEmpty) name,
        ];
        expect(names, isNotEmpty, reason: '$target has a name');
        manager.expectCatalogCopy(names, data);
      }

      phoneTest('About me fits', (tester, manager) async {
        manager.server
          ..writeSelf('self', '$longText\nMe.')
          ..approve('1', '$longText\nYou.');
        await manager.open();
        manager.expectCatalogCopy(textsOnTopRoute(), data);
        for (final text in ['$longText\nMe.', '$longText\nYou.']) {
          await expectReadable(tester, text);
          manager.expectCatalogCopy(textsOnTopRoute(), [
            '$longText\nMe.',
            '$longText\nYou.',
            ...data,
          ]);
        }
        await reveal(tester, manager.words(longName));
        for (final action in [_writtenByMe, ..._rowActions]) {
          await expectUsable(tester, manager, manager.label(action));
        }
      });

      phoneTest('Written by me fits', (tester, manager) async {
        manager.server.write(
          'named',
          longText,
          request: (id: _requests[0].id, title: longTitle),
        );
        await manager.open();
        await manager.showWritten();
        await expectReadable(tester, longText);
        for (final part in [longName, longTitle]) {
          await reveal(tester, manager.words(part));
        }
        await reveal(tester, manager.label(_submitted));
        manager.expectCatalogCopy(textsOnTopRoute(), data);
        for (final action in [_edit, _withdraw]) {
          await expectUsable(tester, manager, manager.label(action));
        }
      });

      phoneTest('both empty lists fit', (tester, manager) async {
        await manager.open();
        for (final show in [() async {}, manager.showWritten]) {
          await show();
          expect(tester.takeException(), isNull);
          final texts = textsOnTopRoute();
          expect(texts.length, greaterThan(3), reason: 'More than headings');
          manager.expectCatalogCopy(texts);
          for (final text in texts) {
            expect(
              tester
                  .getRect(
                    onTopRoute(find.text(text, findRichText: true)).first,
                  )
                  .right,
              lessThanOrEqualTo(smallPhone.width),
            );
          }
          await expectUsable(tester, manager, manager.label(_writtenByMe));
        }
      });

      for (final own in _Own.values) {
        phoneTest('the edit ${own.description} fits above the keyboard', (
          tester,
          manager,
        ) async {
          const keyboard = 300.0;
          manager.server
            ..writeSelf('self', longText)
            ..write(
              'named',
              longText,
              request: (id: _requests[0].id, title: longTitle),
            );
          await manager.openFor(own);
          await reveal(tester, manager.label(_edit));
          await manager.press(manager.label(_edit));
          tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
          await manager.app.settle();
          expect(tester.takeException(), isNull);

          expect(manager.draft, longText);
          manager.expectCatalogCopy(textsOnTopRoute(), data);
          for (final action in [
            if (own == _Own.named) _unlink,
            _cancel,
            own.send,
          ]) {
            await expectUsable(
              tester,
              manager,
              manager.label(action),
              keyboard: keyboard,
            );
          }
        });
      }

      for (final (name, action) in [
        ('removal', _remove),
        ('withdrawal', _withdraw),
      ]) {
        phoneTest('the $name question fits', (tester, manager) async {
          if (action == _remove) {
            manager.server.approve('1', longText);
            await manager.open();
          } else {
            manager.server.write('named', longText);
            await manager.openFor(_Own.named);
          }
          await reveal(tester, manager.label(action));
          await manager.press(manager.label(action));
          expect(tester.takeException(), isNull);
          expect(manager.confirm, findsOneWidget);
          await expectReadable(tester, longText);
          manager.expectCatalogCopy(textsOnTopRoute(), data);
          for (final button in [
            manager.label(_cancel),
            find.descendant(
              of: manager.confirm,
              matching: find.byType(RichText),
            ),
          ]) {
            expect(button, findsOneWidget);
            expect(button.hitTestable(), findsOneWidget);
            final node = tester.getSemantics(button);
            expect(
              node.rect.height,
              greaterThanOrEqualTo(kMinInteractiveDimension),
            );
            expect(spokenTextOf(node).trim(), isNotEmpty);
          }
        });
      }
    });
  }
}
